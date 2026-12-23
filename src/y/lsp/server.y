// Stdio server. Workers retain open documents and the workspace index across edits.
import env;
import io;
import std.memstat;
import json;
import hostos from "../host_linux.y";
import rpc from "./rpc.y";
import serve from "./serve.y";
import dispatch from "./dispatch.y";

// Handle one message, returning the BODY of every frame it produces -- one
// entry per frame, NOT one concatenated string.
//
// That distinction is the framing. A frame is `Content-Length: N` then exactly
// N bytes of one JSON value, so two messages in one write need two headers. The
// first version of this returned a concatenation and the client saw two JSON
// objects where it expected one: a parse error, and then a stream it could no
// longer find its place in. It only showed up once one message could produce
// more than one frame (a buffer whose findings span the file and an import).
def handle_one(st: State, raw: str) -> [str] {
    let out: [str] = [];
    let msg = json.nul();
    if let { value: doc } = json.parse(raw) {
        msg = doc;
    } else {
        // A frame whose body is not JSON gets ParseError and nothing else: there
        // is no id to answer, and a client that sent this has lost sync already.
        // (The parent stays alive; see the fork note at the top.)
        out += serve.error_msg(json.nul(), serve.E_PARSE, "the message body is not JSON");
        return out;
    }
    if (json.as_obj(msg) == none) {
        out += serve.error_msg(json.nul(), serve.E_INVALID_REQUEST, "expected a JSON-RPC object");
        return out;
    };
    let id = dispatch.msg_id(msg);
    let method = dispatch.msg_method(msg);
    if (method == "") {
        // A response to a request this server never made, or garbage with no
        // method. If it carries an id, answer it, because an unanswered id is
        // what makes a client hang.
        if is_some(id) { out += serve.error_msg(id !, serve.E_INVALID_REQUEST, "no method in the message"); }
        return out;
    }
    let p = dispatch.msg_params(msg);
    if (!is_some(id)) {
        // A notification: no reply, whatever happens inside.
        out += dispatch.doc_notification(st, method, p);
    } else {
        let life = dispatch.lifecycle(st, id !, method);
        if is_some(life) {
            out += life !;
        } else if (!st.initialized) {
            // The protocol requires this refusal: the client has not sent
            // rootUri, so imports cannot be resolved, and any answer would use
            // the wrong base directory. LSP makes it a specific code, and a
            // client retries after it.
            out += dispatch.not_initialized(id !);
        } else {
            out += dispatch.doc_request(st, id !, method, p);
        }
    }
    out
}

// Keep the latest text and version for each open document. The supervisor
// reuses byte buffers across edits. Parsed JSON and framing scratch are freed
// after each message, even in the compiler's checked --gc=never build.
type SavedFrame = { data: [byte], size: long };
def saved_frame() -> SavedFrame { { data: [], size: 0 } }
def remember(slot: SavedFrame, text: str) -> void {
    let n = len(text);
    if len(slot.data) < n {
        heap { slot.data = io.buffer(n * 2); }
    }
    for i in 0..n { slot.data[i] = text[i] }
    slot.size = n
}
def frame_copy(slot: SavedFrame) -> str {
    let buf: [byte] = [];
    for i in 0..slot.size { buf += slot.data[i] }
    from_bytes(buf)
}
def recalled(slot: SavedFrame) -> str { from_bytes(slot.data[:slot.size]) }

type OpenFrame = { uri: SavedFrame, content: SavedFrame, version: long };
type LspSession = {
    init: SavedFrame, docs: [OpenFrame], pending: SavedFrame, tail: SavedFrame,
    pid: long, input: long, output: long, count: long, timing: bool
};

def remember_document(s: LspSession, uri: str, content: str, version: long, close: bool = false) -> void {
    if uri == "" { return }
    let free = -1;
    for i in 0..len(s.docs) {
        let d = s.docs[i];
        if d.uri.size == 0 { free = i; continue }
        if recalled(d.uri) == uri {
            if close { d.uri.size = 0 }
            remember(d.content, content);
            d.version = version;
            return
        }
    }
    if close { return }
    if free < 0 {
        free = len(s.docs);
        heap { s.docs += { uri: saved_frame(), content: saved_frame(), version: version }; }
    }
    remember(s.docs[free].uri, uri);
    remember(s.docs[free].content, content);
    s.docs[free].version = version
}

def stop_worker(s: LspSession) -> void {
    if s.pid <= 0 { return }
    fs.close(fs.from_fd(s.input));
    fs.close(fs.from_fd(s.output));
    wait_pid(s.pid);
    s.pid = 0
}

def worker_loop(s: LspSession, root: str, pack: str, wlevel: long, input: long, output: long) {
    if syscall(hostos.nr(33), 2, 1, 0) < 0 { exit(1) }
    let st = serve.server_state(root, pack, wlevel);
    if s.init.size > 0 { dispatch.apply_state(st, recalled(s.init)); }
    for slot in s.docs {
        if slot.uri.size > 0 {
            let uri = recalled(slot.uri);
            serve.doc_put(st, uri, serve.uri_path(uri), recalled(slot.content), slot.version)
        }
    }
    let first = true;
    let reader = rpc.in_new();
    while true {
        let raw = rpc.read_frame(reader, input);
        if raw == none { break }
        // The supervisor snapshot includes the frame that started us.
        if !first { dispatch.apply_state(st, raw!); }
        first = false;
        for body in handle_one(st, raw!) { rpc.write_frame(output, body); }
        // A notification can produce zero or several frames. This private
        // marker cannot be a JSON-RPC object and never goes to the client.
        // Retire large compiler heaps early. The supervisor has a full
        // snapshot even if the last client change was a single character.
        rpc.write_frame(output, if memstat.rss_kb() > 524288 { "retire" } else { "." });
    }
    exit(0)
}

def start_worker(s: LspSession, root: str, pack: str, wlevel: long) {
    let a = metapass.pipe_fds();
    if !a.ok { return }
    let b = metapass.pipe_fds();
    if b.ok {
        let pid = syscall(hostos.nr(57), 17, 0, 0, 0, 0);
        if pid == 0 {
            fs.close(fs.from_fd(a.wfd));
            fs.close(fs.from_fd(b.rfd));
            worker_loop(s, root, pack, wlevel, a.rfd, b.wfd)
        }
        fs.close(fs.from_fd(b.wfd));
        if pid > 0 {
            fs.close(fs.from_fd(a.rfd));
            s.pid = pid;
            s.input = a.wfd;
            s.output = b.rfd;
            s.count = 0;
            return
        }
        fs.close(fs.from_fd(b.rfd));
    }
    fs.close(fs.from_fd(a.rfd));
    fs.close(fs.from_fd(a.wfd));
}

// Read one client frame. Preserve any bytes read ahead into the next frame.
def next_message(s: LspSession) -> bool {
    let r = rpc.in_new();
    for i in 0..s.tail.size { r.buf += s.tail.data[i] }
    let frame = rpc.read_frame(r, 0);
    if frame == none { return false }
    remember(s.tail, from_bytes(r.buf[r.pos:]));
    let raw = frame!;
    remember(s.pending, raw);
    if let { value: doc } = json.parse(raw) {
        let method = dispatch.msg_method(doc);
        let p = dispatch.msg_params(doc);
        let td = serve.field_of(p, "textDocument");
        let uri = serve.str_field(td, "uri");
        if method == "exit" { return false }
        if method == "initialize" {
            remember(s.init, raw);
            s.timing = serve.read_timing(p)
        }
        let version = serve.long_field(td, "version");
        if method == "textDocument/didOpen" {
            if let some(content) = json.as_str(serve.field_of(serve.members_of(td), "text")) {
                remember_document(s, uri, content, version)
            }
        }
        if method == "textDocument/didChange" {
            let previous = "";
            for slot in s.docs {
                if recalled(slot.uri) == uri {
                    if version > 0 && version < slot.version { s.pending.size = 0; return true }
                    previous = recalled(slot.content);
                    break
                }
            }
            if let some(next) = serve.changed_text(previous, serve.field_of(p, "contentChanges")) {
                remember_document(s, uri, next, version)
            }
        }
        if method == "textDocument/didClose" { remember_document(s, uri, "", 0, true) }
        if dispatch.msg_id(doc) == none && (method.starts_with("$/") || method == "initialized") {
            s.pending.size = 0;
            return true
        }
    }
    true
}

def exchange(s: LspSession) {
    let raw = frame_copy(s.pending);
    let start = clock_us();
    if s.pid > 0 {
        rpc.write_frame(s.input, raw);
        let r = rpc.in_new();
        while true {
            let frame = rpc.read_frame(r, s.output);
            if frame == none { break }
            if frame! == "." || frame! == "retire" {
                if frame! == "retire" { stop_worker(s) }
                s.count++;
                if s.timing && clock_us() - start >= 30000 {
                    eprint("ycc lsp: request took " + ((clock_us() - start) / 1000) as str + " ms\n")
                }
                return
            }
            rpc.write_frame(1, frame!);
        }
        stop_worker(s)
    }
    if let { value: doc } = json.parse(raw) {
        if let some(id) = dispatch.msg_id(doc) {
            rpc.write_frame(1, serve.error_msg(id, serve.E_INTERNAL, "analysis worker failed"));
        }
    }
    eprint("ycc lsp: analysis worker failed\n")
}

def serve_main(args: [str], pack: str) -> long {
    let root = (match (env.cwd()) { { value: v } => some(v), { error: _ } => none })!;
    let wlevel = 0;
    let i = 0;
    while i < len(args) {
        let arg = args[i];
        if arg == "--root" && i + 1 < len(args) { i++; root = args[i] }
        else if arg == "--stdio" || arg.starts_with("--clientProcessId=") { }
        else if arg == "--std=source" { pack = "" }
        else if arg == "-W" || arg == "--warnings=extra" { wlevel = 1 }
        else if arg == "-h" || arg == "--help" {
            println("Usage: ycc lsp [--stdio] [--root DIR] [-W] [--std=source]"); return 0
        } else { eprint("ycc lsp: invalid option " + arg + "\n"); return 1 }
        i++
    }
    let s: LspSession = { init: saved_frame(), docs: [], pending: saved_frame(), tail: saved_frame(),
        pid: 0, input: -1, output: -1, count: 0, timing: false };
    while true {
        let more = false;
        region { more = next_message(s); }
        if !more { break }
        if s.pending.size == 0 { continue }
        if s.count >= 64 { stop_worker(s) }
        if s.pid <= 0 { start_worker(s, root, pack, wlevel) }
        region { exchange(s); }
    }
    stop_worker(s);
    0
}

export { serve_main, handle_one };
