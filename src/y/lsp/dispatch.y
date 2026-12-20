// dispatch.y -- one JSON-RPC message in, the frames to send back out.
//
// Split from serve.y so the protocol can be tested without a pipe: every
// function here takes a message STRING and returns a STRING, so a fixture can
// hand-feed a whole conversation and read the answers. server.y owns the worker
// lifetime and the transport.
//
// Two rules shape everything below.
//
//   A notification gets no reply, ever. The protocol says so, and a client that
//   receives a reply to `textDocument/didChange` counts it as a desync and may
//   drop the connection. So the id is looked up FIRST: present means a request,
//   absent means a notification, and the two paths are separate from there on.
//
//   A handler returns a LIST because one message can produce more than one
//   frame: didChange answers with a publishDiagnostics notification, and a
//   request may push diagnostics for an import it touched before its own result.
//   Keeping the frames in an explicit list is what stops those two from
//   interleaving on stdout.

import json;

import serve from "./serve.y";
import bindings from "./bindings.y";
import assist from "./assist.y";
import features from "./features.y";
import workspace from "./workspace.y";

// Apply one incoming frame to the worker. Protocol fixtures use the same path.
def apply_state(st: State, raw: str) -> bool {
    let msg = json.nul();
    if let json.Document doc = json.parse(raw) { msg = doc.value; } else { return false; };
    let method = msg_method(msg);
    let p = msg_params(msg);
    if (method == "initialize") {
        st.initialized = true;
        let roots: [str] = [];
        let configured = serve.str_field(serve.field_of(p, "initializationOptions"), "rootPath");
        if let some(folders) = json.as_arr(serve.field_of(p, "workspaceFolders")) {
            for folder in folders {
                let uri = serve.str_field(folder, "uri");
                if uri.starts_with("file://") { roots += serve.uri_path(uri) }
            }
        }
        let root = json.as_str(serve.field_of(p, "rootUri")) ?? "";
        if len(roots) == 0 && root.starts_with("file://") { roots += serve.uri_path(root) }
        if configured != "" && !(configured in roots) { roots = [configured] }
        if len(roots) > 0 { st.workspace.roots = roots; st.root = roots[0] }
        st.check_on_change = serve.read_check_on_change(p);
        st.timing = serve.read_timing(p);
    }
    else if (method == "shutdown") { st.shutting = true; }
    else if (method == "exit") { serve.on_exit(st); }
    else if (method == "textDocument/didOpen") { serve.note_open(st, p); }
    else if (method == "textDocument/didChange") { serve.note_change(st, p); }
    else if (method == "textDocument/didClose") { serve.note_close(st, p); }
    else if (method == "workspace/didChangeWatchedFiles") {
        let changes = serve.field_of(p, "changes");
        if serve.change_count(changes) == 0 {
            st.workspace.indexed = false;
            if let some(d) = serve.doc_get(st, st.active) { d.analysis.ready = false }
        }
        for i in 0..serve.change_count(changes) {
            serve.invalidate_source(st, serve.uri_path(serve.str_field(serve.change_at(changes, i), "uri")))
        }
    } else { };
    st.exiting
}

// ── classifying a message ───────────────────────────────────────────────

// A request's id, or none for a notification. `id: null` is legal JSON-RPC and
// is how a client sends a notification-shaped thing that expects no answer --
// so a null id counts as absent, which is the safe reading.
def msg_id(msg: json.Val) -> json.Val? {
    let id = json.field(msg, "id");
    if (id != none && json.is_null(id!)) { return none; };
    id
}

def msg_method(msg: json.Val) -> str {
    json.get_str(msg, "method", "")
}

def msg_params(msg: json.Val) -> { str => json.Val } {
    if let some(p) = json.field(msg, "params") { return serve.members_of(p); };
    json.obj()
}

// ── notifications ───────────────────────────────────────────────────────

// What a document notification answers with. An unknown document produces no
// frame: a client that sends didChange for a file it has not opened has a bug,
// and inventing an empty diagnostics list for it would only make the bug harder
// to see from this side.
//
// The reply is a LIST because one message can produce several notifications: a
// buffer whose findings span the file and an import produces one
// publishDiagnostics per file (serve.publish_for), and they must not interleave.
def doc_notification(st: State, method: str, p: { str => json.Val }) -> [str] {
    let out: [str] = [];
    let reply: [str] = [];
    if (method == "textDocument/didOpen") { reply = serve.on_did_open(st, p); }
    else if (method == "textDocument/didChange") { reply = serve.on_did_change(st, p); }
    else if (method == "textDocument/didSave") { reply = serve.on_did_save(st, p); }
    else if (method == "textDocument/didClose") { reply = serve.on_did_close(st, p); }
    else if (method == "initialized") { }
    else if (method == "exit") { serve.on_exit(st); }
    else if (method == "workspace/didChangeConfiguration") { }
    else if (method == "workspace/didChangeWatchedFiles") {
        // Creation can change the module selected by a bare import.
        // For ordinary edits invalidate_source has marked affected files.
        let changes = serve.field_of(p, "changes");
        let all = serve.change_count(changes) == 0;
        for i in 0..serve.change_count(changes) {
            if serve.long_field(serve.change_at(changes, i), "type") == 1 { all = true }
        }
        if all {
            if let some(doc) = serve.doc_get(st, st.active) { doc.analysis.ready = false }
            reply += recheck_all(st)
        } else {
            for uri in st.open {
                if st.docs[uri]!.analysis.findings == none { reply += serve.refresh(st, uri) }
            }
        }
    } else if (method == "$/cancelRequest") {
        // Cancellations are answered by ignoring them. A checker walk finishes in
        // single-digit milliseconds, so a cancelled request is almost always
        // already done; and LSP explicitly permits a server to reply to a
        // cancelled request with the real result if it cannot stop.
    } else if (method == "$/setTrace") {
        // Trace is accepted and discarded: it is how a client turns on verbose
        // logging, and a server that errors on it cannot be debugged by the one
        // tool the protocol gives for that.
    } else {
        // An unknown NOTIFICATION is silently ignored, per the spec. Erroring
        // would start a reply the client is not waiting for.
    }
    // Diagnostics remember the actual transitive splice, including .ycontext.
    // Refresh only affected open importers when an overlay changes.
    if (st.check_on_change && method in ["textDocument/didOpen", "textDocument/didChange", "textDocument/didClose"]) ||
        method == "textDocument/didSave" {
        let changed = serve.str_field(serve.field_of(p, "textDocument"), "uri");
        let full = source_path(serve.uri_path(changed));
        for uri in st.open {
            if uri != changed && full in st.docs[uri]!.analysis.program.dependencies {
                reply += serve.refresh(st, uri)
            }
        }
    }
    out += reply;
    out
}

// Re-check every open document, publishing each. The frames are independent
// notifications and a client applies them in arrival order, so concatenating
// them into one write is safe and saves a write per document.
def recheck_all(st: State) -> [str] {
    let out: [str] = [];
    foreach (uri in st.open) {
        out += serve.refresh(st, uri);
    }
    out
}

// ── requests ────────────────────────────────────────────────────────────

// A request's answer, as a frame. `id` is echoed unchanged: a client's id is an
// opaque token and coercing it (a number as a string, say) makes the reply
// unmatchable.
def doc_request(st: State, id: json.Val, method: str, p: { str => json.Val }) -> str {
    let out = "";
    if method == "textDocument/semanticTokens/full" || method == "textDocument/semanticTokens/range" {
        return features.semantic_tokens(st, id, p)
    }
    if method == "textDocument/inlayHint" || method == "textDocument/codeAction" {
        return features.annotations(st, id, p, method == "textDocument/codeAction")
    }
    if method == "workspace/symbol" { return workspace.workspace_symbols(st, id, p) }
    if (method == "textDocument/formatting") {
        out = serve.do_formatting(st, id, p);
    } else if (method == "textDocument/documentSymbol") {
        out = serve.do_document_symbols(st, id, p);
    } else if (method == "textDocument/definition") {
        out = serve.do_definition(st, id, p);
    } else if (method == "textDocument/hover") {
        out = serve.do_hover(st, id, p);
    } else if (method == "textDocument/completion") {
        out = serve.do_completion(st, id, p);
    } else if method == "textDocument/signatureHelp" {
        out = assist.signature_help(st, id, p);
    } else if method in ["textDocument/references", "textDocument/documentHighlight",
        "textDocument/prepareRename", "textDocument/rename"] {
        out = bindings.binding_request(st, id, p, method);
    } else if (method == "textDocument/rangeFormatting") {
        // Declared unsupported in the capabilities, so this only arrives from a
        // client ignoring them. Answering with an error is honest; formatting the
        // range and pretending is not.
        out = serve.error_msg(id, serve.E_INVALID_PARAMS, "range formatting is not supported");
    } else {
        out = serve.error_msg(id, serve.E_METHOD_NOT_FOUND, "unsupported request: " + method);
    }
    out
}

// The two lifecycle requests, handled before anything else: `initialize` must
// work before the client is allowed to send anything else, and `shutdown` must
// work after everything has stopped.
def lifecycle(st: State, id: json.Val, method: str) -> str? {
    let out: str? = none;
    if (method == "initialize") {
        out = some(serve.do_initialize(st, id));
    } else if (method == "shutdown") {
        st.shutting = true;
        out = some(serve.do_shutdown(id));
    };
    out
}

// A request before `initialize` is an error, not a guess: the client has not
// sent its rootUri, so imports could not be resolved, and answering anyway would
// produce diagnostics with the wrong base directory. LSP makes this a specific
// error code and clients retry after it.
def not_initialized(id: json.Val) -> str {
    serve.error_msg(id, serve.E_NOT_INITIALIZED, "the server has not been initialized")
}

export {
    apply_state,
    msg_id, msg_method, msg_params,
    doc_notification, doc_request, lifecycle, not_initialized, recheck_all
};
