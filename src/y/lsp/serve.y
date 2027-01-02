// Worker document state and LSP handlers. Diagnostics fork from this state.
import json;
import fs;
import io;

import rpc from "./rpc.y";
import diag from "./diag.y";
import pos from "./pos.y";
import fmt from "./fmt.y";
import sym from "./sym.y";
// scan and index for the M4 handlers: the spans and the declarations they
// resolve against. nav is the lookup itself, kept separate so it can be tested
// without a request or a JSON object in the way.
import scan from "./scan.y";
import scope from "./scope.y";
import nav from "./nav.y";
import strm from "./strm.y";
import arrays from "./array_help.y";
import types from "../types.y";
import layouts from "./layout_help.y";
import enums from "./enum_help.y";
import builtinhelp from "./builtin_help.y";
import langschema from "../language_schema.y";
import xref from "./xref.y";
import argbind from "../arguments.y";

// ── the open documents ──────────────────────────────────────────────────

// A buffer owns its analysis. Replacing or closing it releases that version's cache.
type DocAnalysis = { program: ProgramCache, findings: [Finding]?, ready: bool, index: Prepared?, tokens: [Span]?, scope_index: FileIdx? };
type Doc = { uri: str, path: str, text: str, version: long, analysis: DocAnalysis };
type WorkspaceSymbol = { name: str, kind: long, line: long, ch: long };
type WorkspaceFile = { symbols: [WorkspaceSymbol], imports: [str] };
type Workspace = { roots: [str], indexed: bool, files: { str => WorkspaceFile }, dirty: { str => bool } };
type State = {
    workspace: Workspace, active: str,
    docs: { str => Doc }, open: [str],
    root: str, pack: str, wlevel: long,
    shutting: bool, exiting: bool, initialized: bool,
    check_on_change: bool, timing: bool
};

def server_state(root: str, pack: str, wlevel: long) -> State {
    { docs: {}, open: [], active: "", workspace: { roots: [root], indexed: false, files: {}, dirty: {} }, root: root, pack: pack, wlevel: wlevel,
      shutting: false, exiting: false, initialized: false, check_on_change: true, timing: false }
}

def doc_spans(d: Doc) -> [Span] {
    if d.analysis.tokens == none { d.analysis.tokens = some(scan.scan(d.text)) }
    d.analysis.tokens!
}
def doc_scope(d: Doc) -> FileIdx {
    if d.analysis.scope_index == none { d.analysis.scope_index = some(scope.index_spans(d.text, d.path, doc_spans(d))) }
    d.analysis.scope_index!
}

def xref_of(st: State, d: Doc) -> Prepared? {
    // Only one set of expression types and receiver methods is live.
    if st.active != d.uri {
        if let some(prev) = doc_get(st, st.active) { prev.analysis.ready = false }
        st.active = d.uri;
        d.analysis.ready = false
    }
    if (!d.analysis.ready) {
        d.analysis.index = diag.prepare_cached(d.text, doc_dir(st, d.path), d.path, st.pack, d.analysis.program);
        d.analysis.ready = true;
    };
    d.analysis.index
}

// The JSON-RPC error codes this server returns.
const E_PARSE = -32700;
const E_INVALID_REQUEST = -32600;
const E_METHOD_NOT_FOUND = -32601;
const E_INVALID_PARAMS = -32602;
const E_INTERNAL = -32603;
const E_NOT_INITIALIZED = -32002;
const E_REQUEST_CANCELLED = -32800;

// ── message builders ────────────────────────────────────────────────────

def result_msg(id: json.Val, result: json.Val) -> str {
    let m = json.obj();
    m["jsonrpc"] = json.str("2.0");
    m["id"] = id;
    m["result"] = result;
    json.stringify(json.object(m))
}

def error_msg(id: json.Val, code: long, message: str) -> str {
    let e = json.obj();
    e["code"] = json.num(code);
    e["message"] = json.str(message);
    let m = json.obj();
    m["jsonrpc"] = json.str("2.0");
    m["id"] = id;
    m["error"] = json.object(e);
    json.stringify(json.object(m))
}

// A notification carries no id and gets no reply.
def notify_msg(method: str, params: json.Val) -> str {
    let m = json.obj();
    m["jsonrpc"] = json.str("2.0");
    m["method"] = json.str(method);
    m["params"] = params;
    json.stringify(json.object(m))
}

// ── the document table ──────────────────────────────────────────────────

def doc_get(st: State, uri: str) -> Doc? {
    let d: Doc? = st.docs[uri];
    d
}

def doc_has(st: State, uri: str) -> bool {
    uri in st.docs
}

def invalidate_source(st: State, file: str) {
    let full = source_path(file);
    let manifest = full.ends_with("/y.toml");
    if st.workspace.indexed && full.ends_with(".y") { st.workspace.dirty[full] = true }
    for uri in st.open {
        if let some(doc) = doc_get(st, uri) {
            if manifest { doc.analysis.program.project = none }
            let deps = doc.analysis.program.dependencies;
            if len(deps) == 0 || full in deps || manifest || full.ends_with("/.ycontext") {
                doc.analysis.findings = none
            }
        }
    }
    if let some(d) = doc_get(st, st.active) {
        if !d.analysis.ready { return }
        let pr = d.analysis.index;
        if pr == none || manifest || full.ends_with("/.ycontext") || diag.document_file(pr!.origin, full) >= 0 {
            d.analysis.ready = false
        }
    }
}

// Allow edits in ordinary comments to keep the checker tables when
// every source coordinate and every code token is unchanged.
def same_code(old: Doc, fresh: Doc) -> bool {
    if old.text.contains("#{") || fresh.text.contains("#{") { return false }
    let a = doc_spans(old);
    let b = doc_spans(fresh);
    if len(a) != len(b) { return false }
    for i in 0..len(a) {
        let x = a[i];
        let y = b[i];
        if x.kind != y.kind || x.line != y.line || x.col != y.col { return false }
        if x.kind != scan.K_comment && old.text[x.off:x.end] != fresh.text[y.off:y.end] { return false }
    }
    true
}

def editor_overlays(st: State) {
    let sources: { str => str } = {};
    for uri in st.open {
        let d = st.docs[uri]!;
        sources[source_path(d.path)] = d.text
    }
    set_editor_sources(sources)
}

def doc_put(st: State, uri: str, path: str, text: str, version: long) {
    let d: Doc = { uri: uri, path: path, text: text, version: version, analysis: { program: diag.program_cache(), findings: none, ready: false, index: none, tokens: none, scope_index: none } };
    if let some(old) = doc_get(st, uri) {
        if old.text == text { old.version = version; return }
        d.analysis.program = { ...old.analysis.program };
        if let some(tokens) = old.analysis.tokens {
            d.analysis.tokens = some(scan.rescan(old.text, tokens, text));
            if same_code(old, d) {
                d.analysis.findings = old.analysis.findings;
                d.analysis.index = old.analysis.index;
                d.analysis.ready = old.analysis.ready
            }
        }
    } else { st.open += uri }
    invalidate_source(st, path);
    st.docs[uri] = d;
    editor_overlays(st)
}

def doc_drop(st: State, uri: str) {
    if let some(old) = doc_get(st, uri) { invalidate_source(st, old.path) }
    st.open = st.open.filter(u => u != uri);
    // The map cannot hold `none`, so it is rebuilt without the key. An entry
    // left behind would keep a document's text alive forever and would still be
    // found by doc_get.
    let m: { str => Doc } = {};
    foreach (u in st.open) {
        let d = doc_get(st, u);
        if is_some(d) { m[u] = d !; }
    };
    st.docs = m;
    editor_overlays(st)
}

def uri_hex(c: long) -> long {
    if (c >= 48 && c <= 57) { return c - 48; };
    if (c >= 65 && c <= 70) { return c - 55; };
    if (c >= 97 && c <= 102) { return c - 87; };
    -1
};

// file:///abs/path -> /abs/path, and %XX -> that byte. The editor sends URIs;
// the compiler wants a path. Decode percent escapes only.
def uri_path(uri: str) -> str {
    let s = uri;
    if (s[:7] == "file://") { s = s[7:]; }
    let out: [byte] = [];
    let i = 0;
    while (i < len(s)) {
        let c = byte_at(s, i);
        if (c == 37 && i + 2 < len(s)) {          // '%'
            let h = uri_hex(s[i + 1]);
            let l = uri_hex(s[i + 2]);
            if (h >= 0 && l >= 0) {
                out += bytes(chr(h * 16 + l));
                i = i + 3;
            } else {
                out += bytes(chr(c));
                i = i + 1;
            }
        } else {
            out += bytes(chr(c));
            i = i + 1;
        }
    }
    from_bytes(out)
}

// The directory a document's imports resolve against: its own directory, or the
// workspace root for a document that has no path yet. fs has no dirname and
// native.y's dir_of is private, so this is four lines rather than a fix to the
// compiler. It strips the LAST separator only, which is the whole job.
def doc_dir(st: State, p: str) -> str {
    let cut = last_index_of(p, "/");
    if (cut < 0) { st.root } else { p[0:cut] }
}

// ── diagnostics ─────────────────────────────────────────────────────────

// One diagnostic in the protocol's shape. The position is the compiler's own
// 1-based line and BYTE column converted through the document text, because the
// byte column means nothing to a client without it (pos.y).
def diag_json(d: Finding, text: str) -> json.Val {
    let p = pos.to_lsp(text, d.line, d.col);
    let lp = json.obj();
    lp["line"] = json.num(p.line);
    lp["character"] = json.num(p.character);
    let le = json.obj();
    le["line"] = json.num(p.line);
    le["character"] = json.num(p.character + 1);
    let rng = json.obj();
    rng["start"] = json.object(lp);
    rng["end"] = json.object(le);

    let o = json.obj();
    o["range"] = json.object(rng);
    // DiagnosticSeverity: 1 = Error, 2 = Warning. Finding.kind is the same pair.
    o["severity"] = json.num(d.kind);
    o["code"] = json.str(d.code);
    o["message"] = json.str(d.msg);
    // source is what an editor shows as the origin, and it is how a user tells
    // the checker's word from the linter's.
    let src = "ycc";
    if (d.kind == 2) { src = "ycc (lint)"; }
    o["source"] = json.str(src);
    if (d.kind == 2) {
        // DiagnosticTag.Unnecessary = 1: the linter's findings are advice about
        // code that works, which is what a tag is for.
        let tg = json.obj();
        tg["value"] = json.num(1);
        o["tags"] = json.array([json.object(tg)]);
    }
    json.object(o)
}

// One publishDiagnostics params value: the diagnostics, under `uri`.
//
// `version` is the document's own version, or NO_VERSION when we are publishing
// for a file this server was not told about. The spec says an omitted version
// means "whatever the editor's buffer is", which is the truth for an import the
// editor never opened; sending 0 instead would be a claim, and a client that
// believed it would discard diagnostics as stale.
const NO_VERSION = -1;

def publish_params(uri: str, version: long, items: [json.Val]) -> json.Val {
    let di = json.obj();
    di["uri"] = json.str(uri);
    if (version >= 0) { di["version"] = json.num(version); }
    di["diagnostics"] = json.array(items);
    json.object(di)
}

// The notifications for one document -- ONE PER FILE, which the protocol
// requires and which the first implementation got wrong.
//
// publishDiagnostics is keyed by URI, so a diagnostic found in an IMPORTED file
// has to be published in a notification for THAT file's URI. Publishing it in
// the main document's notification looks right and is not: the client stores it
// against main.y, and the squiggle lands on main.y's line 1 instead of on
// helper.y's line 2. The compiler does report per-file (diag.check maps every
// finding through origin_at), so the information is there and only the grouping
// was missing.
//
// The document's own findings use `d.uri` verbatim -- the editor may have sent
// a URI with percent escapes, or an `untitled:` one, and echoing back exactly
// what we were given is the only way to be sure it matches. Any other file is a
// real path on disk, so it gets a file:// URI built here.
def publish_for(st: State, d: Doc) -> [str] {
    let found = diag.diagnose_cached(d.text, doc_dir(st, d.path), d.path, st.pack, st.wlevel, d.analysis.program);
    d.analysis.findings = some(found);
    publish_findings(st, d, found)
}

def publish_findings(st: State, d: Doc, found: [Finding]) -> [str] {
    let out: [str] = [];

    // Group the RAW findings by file first, then convert. The conversion needs
    // the text of the file the finding is in -- a byte column is only an offset
    // once you know the line's bytes -- so doing it per group means reading each
    // file once instead of once per finding.
    let mine: [Finding] = [];
    let order: [str] = [];
    let theirs: { str => [Finding] } = {};
    foreach (f in found) {
        if (f.file == d.path) {
            mine += f;
        } else {
            let list = theirs[f.file];
            if (is_some(list)) {
                let grown: [Finding] = list !;
                grown += f;
                theirs[f.file] = grown;
            } else {
                let first: [Finding] = [f];
                theirs[f.file] = first;
                order += f.file;
            }
        }
    }

    // The document's own findings first, under the URI the editor sent: an
    // editor showing one file at a time should show the right thing at once.
    let own: [json.Val] = [];
    foreach (f in mine) { own += diag_json(f, d.text); }
    out += notify_msg("textDocument/publishDiagnostics", publish_params(d.uri, d.version, own));

    foreach (f in order) {
        let list = theirs[f];
        if is_some(list) {
            let items: [json.Val] = [];
            let text = other_text(st, f);
            foreach (x in list !) { items += diag_json(x, text); }
            out += notify_msg("textDocument/publishDiagnostics", publish_params(path_uri(f), NO_VERSION, items));
        }
    }
    out
}

// The text a finding in another file should be measured against: the editor's
// buffer if that file is open here (its unsaved edits are what the user is
// looking at), else what is on disk, else "" -- and with "" every column lands
// at 0, which is wrong but visible, where a wrong non-zero column is not.
def other_text(st: State, f: str) -> str {
    let out = "";
    let u = path_uri(f);
    if (doc_has(st, u)) {
        let got = doc_get(st, u);
        if is_some(got) { out = got !.text; }
    } else {
        let read = (match (fs.read_text(f)) { { value: v } => some(v), { error: _ } => none });
        if is_some(read) { out = read !; }
    }
    out
}

// A path to a file:// URI, percent-encoding what needs it. The inverse of
// uri_path. Only the characters that actually break a URI are escaped -- a
// space, a '#' and a '?' -- because a client that receives an over-escaped path
// may fail to open it, and the alternative (escaping everything) makes the URIs
// in a log unreadable.
def path_uri(p: str) -> str {
    let out = "file://";
    let i = 0;
    while (i < len(p)) {
        let c = byte_at(p, i);
        if (c <= 32 || c >= 127 || c == 35 || c == 63 || c == 37) {
            let hexd = "0123456789ABCDEF";
            out += "%" + hexd[c / 16] + hexd[c % 16];
        } else {
            out += chr(c);
        }
        i = i + 1;
    }
    out
}

// Re-check a document and return the notifications to send, one per file that
// has a finding. Empty when the document is no longer open -- an editor that
// closed the file mid-request wants no diagnostics for it, and stale ones are
// worse than none.
//
// A file that had findings last time and has none now gets an EMPTY list rather
// than no notification: publishing nothing leaves the previous squiggles on
// screen forever, which is the single most complained-about bug in this area.
def refresh(st: State, uri: str) -> [str] {
    let out: [str] = [];
    let got = doc_get(st, uri);
    if is_some(got) { out = publish_for(st, got !); }
    out
}

// ── the document lifecycle ──
//
// The worker applies a notification before building its reply. The
// supervisor separately maintains the complete text for crash recovery.

// textDocument/didOpen, state only.
def note_open(st: State, p: { str => json.Val }) {
    let td = field_of(p, "textDocument");
    let uri = str_field(td, "uri");
    let text = json.as_str(field_of(members_of(td), "text"));
    let version = long_field(td, "version");
    if (uri != "" && text != none) {
        doc_put(st, uri, uri_path(uri), text!, version);
    }
}

// Apply each range to the result of the preceding change. A missing range
// replaces the whole buffer, including during supervisor replay.
def edit_offset(text: SrcDoc, point: json.Val) -> long {
    let fields = members_of(point);
    let line = json.as_long(field_of(fields, "line")) ?? -1;
    let col = json.as_long(field_of(fields, "character")) ?? -1;
    if line < 0 || col < 0 { return -1 }
    if line >= len(text.starts) { return len(text.src) }
    let row = pos.doc_line(text, line + 1);
    if row.ends_with("\r") { row = row[:len(row) - 1] }
    let off = pos.byte_column(row, col) - 1;
    if pos.u16_len(row, off) > col { return -1 }
    text.starts[line] + off
}

def changed_text(previous: str, changes: json.Val) -> str? {
    let text = previous;
    if change_count(changes) == 0 { return none }
    for i in 0..change_count(changes) {
        let ch = change_at(changes, i);
        let replacement = json.as_str(field_of(members_of(ch), "text"));
        if replacement == none { return none }
        if let some(r) = json.field(ch, "range") {
            let src = pos.doc_of(text);
            let a = edit_offset(src, field_of(members_of(r), "start"));
            let b = edit_offset(src, field_of(members_of(r), "end"));
            if a < 0 || b < a { return none }
            text = text[:a] + replacement! + text[b:]
        } else { text = replacement! }
    }
    some(text)
}

def note_change(st: State, p: { str => json.Val }) {
    let td = field_of(p, "textDocument");
    let uri = str_field(td, "uri");
    let old = doc_get(st, uri);
    let version = long_field(td, "version");
    if old != none && version > 0 && version < old!.version { return }
    let before = if old == none { "" } else { old!.text };
    if let some(text) = changed_text(before, field_of(p, "contentChanges")) {
        if uri != "" { doc_put(st, uri, uri_path(uri), text, version) }
    }
}

// The `exit` notification. It arrives with no id and gets no reply: it is the
// client saying it is finished, and answering it would be a frame the client is
// not reading. Only the flag matters, and only the parent sets it -- the parent
// is what decides to stop the loop.
def on_exit(st: State) {
    st.exiting = true;
}

// textDocument/didClose, state only.
def note_close(st: State, p: { str => json.Val }) {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    if (uri != "") { doc_drop(st, uri); }
}

// textDocument/didOpen, reply only.
def on_did_open(st: State, p: { str => json.Val }) -> [str] {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let out: [str] = [];
    if (doc_has(st, uri)) { out = refresh(st, uri); }
    out
}

// textDocument/didChange, reply only.
//
// The document has ALREADY been updated by `note_change` before this runs --
// `doc_notification` does the state and this does the reply -- so with R1.8 off
// this publishes nothing and the buffer stays current. That split is the whole
// point: the other reading of the setting ("ignore changes") would leave hover,
// completion and formatting answering about text the user has
// already replaced, which is worse than the slow check the switch exists for.
def on_did_change(st: State, p: { str => json.Val }) -> [str] {
    let out: [str] = [];
    if (st.check_on_change) {
        let uri = str_field(field_of(p, "textDocument"), "uri");
        if let some(doc) = doc_get(st, uri) {
            if let some(found) = doc.analysis.findings { out = publish_findings(st, doc, found) }
            else { out = refresh(st, uri) }
        }
    };
    out
}

// textDocument/didSave, reply only. The buffer is the truth, not the file:
// re-checking the text on disk would report on a version the editor has already
// moved past. So this only re-publishes what is in memory.
def on_did_save(st: State, p: { str => json.Val }) -> [str] {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let out: [str] = [];
    if (doc_has(st, uri)) { out = refresh(st, uri); }
    out
}

// textDocument/didClose, reply only: an empty diagnostics list, so the editor
// does not keep showing squiggles for a file the user has closed.
def on_did_close(st: State, p: { str => json.Val }) -> [str] {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let out: [str] = [];
    if (uri != "") {
        let items: [json.Val] = [];
        out += notify_msg("textDocument/publishDiagnostics", publish_params(uri, NO_VERSION, items));
    }
    out
}

// ── requests ────────────────────────────────────────────────────────────

// initialize: what this server can do. The flags are load-bearing, not
// decoration -- an editor reads them and changes how it calls us, so claiming a
// capability and not honouring it corrupts the client's own state.
// R1.8: `initializationOptions.checkOnChange`, absent or not a bool meaning ON.
//
// The DEFAULT is on, which is the behaviour this server has always had, so a
// client that sends nothing gets what it got before the setting existed. A
// malformed value is also "on" rather than an error: this is a performance switch,
// and refusing to start over it would be a worse outcome than checking when the
// user asked not to.
// `initializationOptions.timing`: whether to write the per-request timing lines.
// Read in the PARENT, for the same reason read_check_on_change is (dispatch.y
// apply_state) -- a flag set in do_initialize lives in the child that read it.
def read_timing(p: { str => json.Val }) -> bool {
    let out = false;
    let io = members_of(field_of(p, "initializationOptions"));
    let got = field_of(io, "timing");
    if let json.Bool b = got { out = b.b; };
    out
}

def read_check_on_change(p: { str => json.Val }) -> bool {
    let out = true;
    // `members_of` because `initializationOptions` is a `json.Val` -- a value
    // that may not be an object at all -- and `field_of` wants a map.
    let io = members_of(field_of(p, "initializationOptions"));
    let got = field_of(io, "checkOnChange");
    if let json.Bool b = got { out = b.b; };
    out
}

// The worker has already read initialization options in dispatch.apply_state.
def do_initialize(st: State, id: json.Val) -> str {
    st.initialized = true;
    let sync = json.obj();
    sync["openClose"] = json.boolean(true);
    sync["change"] = json.num(2);
    sync["save"] = json.boolean(true);

    // Formatting on demand. Not a range formatter: fmt.fmt is whole-file, and a
    // range format would have to survive the client's own indentation.
    let caps = json.obj();
    caps["textDocumentSync"] = json.object(sync);
    caps["documentFormattingProvider"] = json.boolean(true);

    // The outline. documentSymbolProvider with `true` means "hierarchical", which
    // is what this server returns (a DocumentSymbol[] with children), so the
    // flag is not merely advertising: it selects the response shape.
    caps["documentSymbolProvider"] = json.boolean(true);

    // Navigation (M4). Three flags, all `true` because all three are answered
    // from this file's own declarations -- see nav.y's header for what that
    // does and does not cover. Advertising only what is answered is the same
    // rule as the diagnosticProvider note below: a client reads a capability as
    // a promise and changes what it offers the user because of it.
    caps["definitionProvider"] = json.boolean(true);
    caps["hoverProvider"] = json.boolean(true);
    caps["workspaceSymbolProvider"] = json.boolean(true);
    caps["semanticTokensProvider"] = json{"legend": {
        "tokenTypes": ["variable", "function", "parameter", "type", "property", "method", "namespace", "keyword", "enumMember", "typeParameter", "number"],
        "tokenModifiers": ["declaration", "readonly", "defaultLibrary"]}, "full": true, "range": true};
    caps["inlayHintProvider"] = json.boolean(true);
    caps["codeActionProvider"] = json{"codeActionKinds": ["quickfix", "refactor.rewrite"]};
    caps["renameProvider"] = json{"prepareProvider": true};
    caps["referencesProvider"] = json.boolean(true);
    caps["documentHighlightProvider"] = json.boolean(true);
    let signatures = json.obj();
    signatures["triggerCharacters"] = json.array([json.str("("), json.str(",")]);
    caps["signatureHelpProvider"] = json.object(signatures);
    // The trigger characters are what a client uses to ask WITHOUT the user
    // pressing anything. "." is the one that matters (a member name) and "_" is
    // there because Y names are underscore-separated and typing one usually
    // means the user is part-way through a name.
    let cp = json.obj();
    let trg: [json.Val] = [];
    trg += json.str(".");
    trg += json.str("_");
    cp["triggerCharacters"] = json.array(trg);
    cp["completionItem"] = json{"labelDetailsSupport": true};
    caps["completionProvider"] = json.object(cp);

    // NOTE: no `diagnosticProvider` here, on purpose.
    //
    // That capability means PULL diagnostics -- the client asks, via
    // textDocument/diagnostic, and expects a DocumentDiagnosticReport. This
    // server PUSHES them: textDocument/publishDiagnostics, which needs no
    // capability at all. Advertising the pull model while implementing only the
    // push one is not a harmless extra: VS Code switches to pulling, gets
    // -32601 for every document, and -- having switched -- IGNORES the
    // notifications still being pushed. The first version of this advertised it,
    // and the result was a server that looked fine in a hand-written test and
    // showed no diagnostics at all in a real editor. (`client-check.js` now
    // behaves like the editor here: if the capability appears, it pulls.)
    //
    // Implementing the pull model properly is the alternative, and it is worth
    // doing eventually -- a pull report is version-tagged, so a client can
    // discard a stale one instead of showing it. Until then, do not claim it.

    let r = json.obj();
    r["capabilities"] = json.object(caps);
    let info = json.obj();
    info["name"] = json.str("ycc");
    info["version"] = json.str("1");
    r["serverInfo"] = json.object(info);
    result_msg(id, json.object(r))
}

// shutdown: say nothing, and wait for exit. A server that answers shutdown and
// keeps serving is one an editor cannot restart without killing the process.
def do_shutdown(id: json.Val) -> str {
    result_msg(id, json.nul())
}

// textDocument/formatting: the whole document, formatted.
//
// The edit replaces the whole document, because a formatter that rewrites line
// breaks cannot describe its result as a small range. fmt.fmt returns none for a
// buffer that does not lex (R3.4), and the answer then is NO edits -- which
// leaves the user's broken buffer as they typed it rather than half-rewritten.
def do_formatting(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let edits: [json.Val] = [];
    let got = doc_get(st, uri);
    if is_some(got) {
        let d: Doc = got !;
        let body = fmt.fmt(d.text);
        if is_some(body) {
            let text2 = body !;
            // Already formatted? Then no edits at all: an editor may treat an
            // empty edit list as a reason to re-derive its undo history, and
            // losing undo for a no-op format is worse than doing nothing.
            if (text2 != d.text) {
                let e0 = json.obj();
                e0["line"] = json.num(0);
                e0["character"] = json.num(0);
                let rng = json.obj();
                rng["start"] = json.object(e0);
                rng["end"] = end_position(d.text);
                let ed = json.obj();
                ed["range"] = json.object(rng);
                ed["newText"] = json.str(text2);
                edits += json.object(ed);
            }
        }
    }
    result_msg(id, json.array(edits))
}

// textDocument/documentSymbol: the outline, hierarchical.
def do_document_symbols(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let items: [json.Val] = [];
    let got = doc_get(st, uri);
    if is_some(got) {
        let d: Doc = got !;
        items = symbols_json(sym.symbols(pos.doc_of(d.text)));
    }
    result_msg(id, json.array(items))
}

// ── navigation (M4) ──────────────────────────────────────────────────────
//
// Navigation, highlighting and refactoring share the document's spans
// and scope index. Only the active document owns the compiler type tables.
//
// The index is a function of the buffer, so a request against a document the
// editor has not opened (or has closed) has no text to index and answers
// empty. That is deliberate: reading the file from disk would answer about a
// version of the file the user is not looking at.

// The request's position, as a 0-based (line, utf16 character) pair. A missing
// or malformed position is (-1, -1), which resolves to no word -- the handlers
// below share this, so a client that omits the field gets an empty answer
// rather than one handler being stricter than another.
def request_position(p: { str => json.Val }) -> Pos {
    let out: Pos = { line: -1, character: -1 };
    let m = members_of(field_of(p, "position"));
    // Both fields must be there. A position of line 0 / character 0 is a real
    // one (the top-left corner), so "absent" cannot be 0 -- hence -1, and hence
    // checking for the fields rather than defaulting them.
    let ln = field_of(m, "line");
    let gotl = json.as_long(ln);
    if is_some(gotl) {
        let ch = field_of(m, "character");
        let gotc = json.as_long(ch);
        if is_some(gotc) { out = { line: gotl !, character: gotc ! }; };
    };
    out
}

// The word at the request's position, and the text it is in. A record rather
// than a pair because Y has no tuples, and an option FIELD rather
// than a `Hit?` whole because "no word" and "no document" are different
// answers that happen to coincide for these callers.
type Under = { hit: Hit?, text: str };

// The word at the request's position, or nothing. `text` is "" when the
// document is not open, which the callers read as "no word" as well -- see the
// note above about not reading the file from disk.
def word_under(st: State, p: { str => json.Val }) -> Under {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let got = doc_get(st, uri);
    let nothing: Under = { hit: none, text: "" };
    if is_some(got) {
        let d: Doc = got !;
        let at = request_position(p);
        if (at.line >= 0) {
            let sps = doc_spans(d);
            let col = pos.from_lsp(d.text, at.line, at.character);
            let off = scan.off_at(d.text, pos.src_line(at.line), col);
            if (off >= 0) {
                return { hit: nav.ident_at(sps, d.text, off), text: d.text };
            };
        };
    };
    nothing
}

// A one-line position object, for a Location's range.
def lsp_pos(line: long, character: long) -> json.Val {
    let o = json.obj();
    o["line"] = json.num(line);
    o["character"] = json.num(character);
    json.object(o)
}

// textDocument/definition: where the name under the cursor is declared.
//
// `null` -- not an empty array -- when there is nothing to point at. The
// protocol says a Location | Location[] | LocationLink[] | null, and null is
// the "no definition here" answer; an empty array claims the question was
// asked and found nothing, which is the same thing said worse. An editor
// treats them alike, so this is for the reader, not the client.
def do_definition(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let u = word_under(st, p);
    let h: Hit? = u.hit;
    let answer = json.nul();
    if (h != none && u.text != "") {
        let w: Hit = h !;
        let got = doc_get(st, str_field(field_of(p, "textDocument"), "uri"));
        if is_some(got) {
            let d: Doc = got !;
            // Where it is DECLARED, which is the buffer's own index first and
            // then the spliced program's -- so an imported name answers, and the
            // answer can name a file the client does not have open.
            let at = request_position(p);
            let member = after_dot(u.text, w.off);
            let spans = doc_spans(d);
            let found: Where? = none;
            if member {
                let obj = types.unfold(type_of_object(st, d, w.line, object_col(d.text, spans, w.off), w.off));
                if types.is_value_record(obj) && types.pack_offset(obj, w.name) >= 0 {
                    if let some(pr) = xref_of(st, d) { found = serve_value_field(d, pr, obj, w.name) }
                }
            } else {
                // A field declaration is not a use of a lexical namesake.
                let owner = layouts.field_owner_name(u.text, spans, w.off);
                if owner != "" {
                    if let some(pr) = xref_of(st, d) {
                        let obj = layouts.layout_named(owner);
                        if types.is_value_record(obj) { found = serve_value_field(d, pr, obj, w.name) }
                    }
                }
            }
            if found == none {
                found = resolve_name(st, d, w.name, member, at.line, w.ch, member_object_name(d.text, spans, w.off))
            }
            if (is_some(found)) {
                let wh: Where = found !;
                let r = json.obj();
                r["start"] = lsp_pos(wh.line, wh.ch);
                r["end"] = lsp_pos(wh.line, wh.ch + len(wh.dcl.name));
                let loc = json.obj();
                // The TARGET's uri. For the buffer's own declaration that is the
                // document's own uri verbatim -- the editor may have sent one with
                // percent escapes, or an `untitled:` one, and echoing back
                // exactly what we were given is the only way to be sure it
                // matches. A file that is not this document is a real path on
                // disk, so it gets a file:// URI built here.
                loc["uri"] = json.str(if (wh.cross) { file_uri(wh.path) } else { d.uri });
                loc["range"] = json.object(r);
                answer = json.object(loc);
            };
        };
    };
    result_msg(id, answer)
}

// The type the CHECKER inferred for the expression at the word under the cursor,
// or "" when it indexed nothing there.
//
// This is types.expr_type read out of the compiler's own table (9.2 A2), over the
// spliced program's own coordinates -- which is why it needs `mine`, the buffer
// line to spliced line map. The server never infers a type, never re-derives one,
// and never prints one the checker did not produce: an empty answer here becomes
// no type in the hover, not a guess.
//
// `ch` is a 0-based LSP character. The compiler's columns are 1-based BYTES, so
// this converts twice and says so, because getting either wrong is a type that is
// merely plausible.
// `tunk()`, not `tnone()`, for "the checker has no answer here". `tnone` is a type
// a program can write, so returning it made "no answer" indistinguishable from "the
// checker says none" -- and a caller testing for it never fired. That is the same
// rule types.expr_type follows, and for the same reason.
def type_at(st: State, d: Doc, line: long, ch: long) -> Type {
    let out: Type = expr_type(0, 0);
    let x = xref_of(st, d);
    if is_some(x) {
        let pr: Prepared = x !;
        // line + 1, and the "+ 1" is the whole bug this had for an hour: an LSP
        // position is 0-based and `mine` is indexed by the compiler's 1-based
        // lines. Missing the conversion silently queries the preceding line.
        let sl = xref.indexed_line(pr.mine, line + 1);
        if (sl > 0) {
            let bcol = pos.from_lsp(d.text, line, ch);
            let t = expr_type(sl, bcol);
            if (t.k != K.tunk) { out = t; };
        };
    };
    out
}

// A type the server holds but must not answer with: `none_type()` is the
// checker's own "this expression has no type" (`tnone`), and every caller below
// tests `k` before printing, so nothing here can reach a hover or a completion
// item as a type. It exists only so a caller has a Type to hold.
def none_type() -> Type { type_node({ k: K.tnone }) }

def inferred_at(st: State, d: Doc, line: long, ch: long) -> str {
    let out = "";
    let x = xref_of(st, d);
    if is_some(x) {
        let pr: Prepared = x !;
        let sl = xref.indexed_line(pr.mine, line + 1);
        if (sl > 0) {
            // from_lsp ALREADY returns a 1-based byte column -- that is its
            // documented contract, the same one tline/tcol give -- so there is no
            // +1 here. There was one, and it made every request ask about the
            // character after the one under the cursor.
            let bcol = pos.from_lsp(d.text, line, ch);
            let t = expr_type(sl, bcol);
            if (t.k == K.tunk) {
                // A member NAME. `a.b` records the FIELD's type under the dot
                // rather than under the name, because that is where the Dot node
                // sits; so a request about the name asks about the character
                // before it.
                //
                // Asked at the NAME first and only then at the dot, so a name
                // that does have its own entry -- a local, a parameter -- is
                // answered from that entry and never from a neighbour's. Asking
                // the dot first would answer `x.y`'s `y` with whatever `x`'s
                // type happens to be.
                let dcol = before_dot_col(d.text, line, ch);
                if (dcol >= 0) {
                    let t2 = expr_type(sl, pos.from_lsp(d.text, line, dcol));
                    if (t2.k != K.tunk) { t = t2; };
                };
            };
            // tunk is types.expr_type's "nothing here" sentinel. It renders as
            // `<error>`, which in a hover would read as a diagnostic about the
            // user's code, so it is tested for rather than printed.
            if (t.k != K.tunk) { out = tstr(t); };
        };
    };
    out
}

// The 0-based character column of the `.` immediately before the word starting
// at `ch` on `line`, or -1 when there is none.
//
// One byte back is enough for `x.y`, and `x . y` is not code anyone writes. The
// limit is stated rather than papered over: a chain like `a.b.c` asks about the
// dot before `c`, which is `b`'s -- the OBJECT of that dot -- and the table holds
// the whole `a.b` under it, so the answer is the object's type rather than `c`'s.
// That is the same class of thing the string methods do (a `.` with no type to go
// on answers from a fixed table), and it is why the completion side refuses a
// member whose object is not a single identifier.
def before_dot_col(text: str, line: long, ch: long) -> long {
    let out = -1;
    if (ch > 0) {
        let lb = pos.line_bytes(text, pos.src_line(line));
        // ch is a 0-based CHARACTER; every byte before an ASCII identifier is
        // ASCII, so one byte back is the right byte for the case that matters.
        if (ch < len(lb)) {
            if (byte_at(lb, ch - 1) == 46) { out = ch - 1; };
        };
    };
    out
}

// A real path on disk as the file:// URI the protocol uses. The buffer's OWN uri
// is never passed through this: it came from the client and is echoed verbatim
// instead (see do_definition), because only the client's own spelling is
// guaranteed to match what it sent.
def file_uri(path: str) -> str { path_uri(path) }

// Where a name is DECLARED, across files. none when nothing declares it.
//
// Two steps, and the second is the whole of the cross-file case:
//
//   1. the spliced program's own top-level index (`xref`), which is where an
//      imported module's declarations are -- a splice inlines it at top level,
//      and the renamer gave each binding a name shared by its definition and its
//      uses;
//   2. the target file's OWN span index, for the exact position of the name --
//      the AST's is the keyword, not the name, and the positions have always come
//      from `scope`.
//
// Returns the target file's path, a 0-based LSP line and character, and the
// target's IdxDecl, so hover can reuse it. `own` is the buffer's own path, for
// telling "the answer is in this file" from "it is in another".
type Where = { path: str, line: long, ch: long, dcl: IdxDecl, cross: bool };

def serve_type_name(t: Type) -> str {
    let name = types.type_identity(t);
    if name.starts_with("~") { name = name[1:] }
    if name.starts_with("!") { name = name[1:] }
    name
}

def serve_property_detail(p: ComputedProperty) -> str {
    let name = serve_type_name(p.typ);
    let access = p.getter == "" ? "set" : p.setter == "" ? "get" : "get, set";
    (name == "" || name.contains("$") ? tstr(p.typ) : name) + "  [" + access + "]"
}

// A linked unit can be split across sibling files. Use the pack's list,
// not a directory walk, and resolve it beside the installed entry point.
def serve_unit_paths(pr: Prepared, modname: str) -> [str] {
    let out: [str] = [];
    let entry = std_lib_path(modname);
    if entry == "" { return out }
    out += source_path(entry);
    for u in pr.units {
        if u.name != modname { continue }
        for i in 1..len(u.files) {
            let part = u.files[i];
            if dir_of_path(part) == dir_of_path(u.files[0]) {
                out += source_path(dir_of_path(entry) + "/" + basename_of(part))
            }
        }
    }
    out
}

// Exact declaration coordinates survive a splice. Linked std methods
// instead carry the receiver type and parameter names of the chosen
// overload. Don't jump if those still leave multiple candidates.
def method_where(d: Doc, own: FileIdx, pr: Prepared, method: str, member: bool = true) -> Where? {
    let key = xref.strip_uniq(method);
    let name = method_key(key);
    let access = parser.accessor_kind(key);
    let at = pr.methods[key];
    let files: [str] = [];
    let receiver = "";
    let params: [str] = [];
    if let some(file) = pr.files[key] { files += file }
    else {
        let cut = index_of(key, ".");
        if cut < 0 { return none }
        let modname = key[:cut];
        files = serve_unit_paths(pr, modname);
        let ft = types.bind_type(method);
        if ft.k == K.tfunc && len((ft as TFunc).args) > 0 {
            let id = serve_type_name((ft as TFunc).args[0]);
            receiver = id[last_index_of(id, ".") + 1:]
        }
        for u in pr.units {
            if u.name != modname { continue }
            for sig in u.dfl {
                if sig.name == key[cut + 1:] { params = sig.params; break }
            }
        }
    }
    let out: Where? = none;
    for file in files {
        let cross = source_path(file) != source_path(d.path);
        let text = cross ? source_read(file) ?? "" : d.text;
        if cross && (!text.contains(name) || (receiver != "" && !text.contains(receiver))) { continue }
        let spans = cross ? scan.scan(text) : doc_spans(d);
        let idx = cross ? scope.index_spans(text, file, spans) : own;
        for i in 0..len(idx.decls) {
            let dc = idx.decls[i];
            if dc.name != name || (dc.kind != scope.D_METHOD && dc.kind != scope.D_PROPERTY) { continue }
            if scope.scope_accessor(spans, text, dc.order) != access { continue }
            if at != none {
                if dc.line + 1 != at! / 65536 || spans[dc.order].col != at! % 65536 { continue }
            } else {
                let rp = scope.scope_prev_code(spans, dc.order);
                if access != "" { rp = scope.scope_prev_code(spans, rp) }
                let ty = scope.scope_prev_code(spans, rp);
                if receiver != "" && (ty < 0 || scope.scan_word(text, spans[ty]) != receiver) { continue }
                // Receiver declarations enter the index immediately before
                // their parameters (receiver first).
                let matches = true;
                for j in 0..len(params) {
                    let next = i + 1 + j;
                    if next >= len(idx.decls) || idx.decls[next].kind != scope.D_PARAM || idx.decls[next].name != params[j] {
                        matches = false;
                        break
                    }
                }
                if !matches { continue }
            }
            if out != none { return none }
            let bound = member ? { ...dc, detail: scope.header_text(spans, text, dc.order) } : dc;
            out = some({ path: file, line: dc.line, ch: dc.ch, dcl: bound, cross })
        }
    }
    out
}

// A value field has no standalone binding. Its type's declaration line
// identifies the file, even in a flattened import with a local alias.
def serve_value_field(d: Doc, pr: Prepared, receiver: Type, name: str) -> Where? {
    let ident = types.identity_of(receiver);
    let owner = xref.strip_uniq(serve_type_name(receiver));
    let cut = last_index_of(owner, ".");
    let files: [str] = [];
    let line = -1;
    if ident.line > 0 {
        let loc = origin_position(pr.origin, ident.line);
        files += loc.file;
        line = loc.line - 1
    } else if cut >= 0 { files = serve_unit_paths(pr, owner[:cut]) }
    let local = owner[cut + 1:];
    for file in files {
        let cross = source_path(file) != source_path(d.path);
        let text = cross ? source_read(file) ?? "" : d.text;
        if cross && !text.contains(local) { continue }
        let spans = cross ? scan.scan(text) : doc_spans(d);
        let idx = cross ? scope.index_spans(text, file, spans) : doc_scope(d);
        for dc in idx.decls {
            if dc.kind != scope.D_TYPE || dc.name != local || (line >= 0 && dc.line != line) { continue }
            for j in scope.value_fields(spans, text, dc.order) {
                let field = spans[j];
                if scope.scan_word(text, field) != name { continue }
                let at = pos.to_lsp(text, field.line, field.col);
                let decl = { ...dc, name, kind: scope.D_PROPERTY, line: at.line, ch: at.character,
                    end_line: at.line, end_ch: at.character + len(name), order: j, doc: "" };
                return some({ path: file, line: at.line, ch: at.character, dcl: decl, cross })
            }
        }
    }
    none
}

// `mod_of` is the name of the object when the cursor is on a member -- `bn` in
// `bn.NLIMB` -- and "" otherwise. It is what makes a MODULE member navigable.
def resolve_name(st: State, d: Doc, name: str, member: bool, line: long, ch: long, mod_of: str) -> Where? {
    let out: Where? = none;
    // The buffer first: a local is a better answer than an import of the same
    // name, and the single-file index already knows the scope rules.
    //
    // UNLESS the name is after a `.`, in which case the buffer's own top-level
    // bindings are not candidates at all -- `helper.helper` names a member of
    // the module `helper`, and answering with the buffer's own `import helper`
    // line sends the user to the import instead of the definition, which is the
    // one place go-to-definition must not go wrong. (That import binding is named
    // after the module, so it collides with every member lookup.)
    let own = doc_scope(d);
    let here: IdxDecl? = none;
    if (!member) { here = nav.find_decl(own, name, line, ch); };
    if (member || (here != none && here!.kind == scope.D_METHOD)) {
        let indexed = xref_of(st, d);
        if (indexed != none) {
            let pr = indexed!;
            let sl = xref.indexed_line(pr.mine, line + 1);
            let method = method_at(sl, pos.from_lsp(d.text, line, ch));
            if (method != "") { return method_where(d, own, pr, method, member); };
        };
    };
    let selected = here != none && here!.kind == scope.D_SELECTED;
    if (selected || member) {
        let local = if (selected) { name } else { mod_of };
        let binding = own.imports[local];
        if (binding != none) {
            let spec = binding!;
            if (selected) {
                foreach (item in spec.items) {
                    if (item.local == name) { name = item.member; break; };
                };
                here = none;
                member = true;
            };
            if (spec.path == "") { mod_of = spec.name; };
            // Type declarations are gone from the renamed tree. Resolve a
            // selected path directly, and a local module before std.
            if (!spec.standard) {
                let file = if (spec.path != "") { spec.path } else { spec.name + ".y" };
                let target = if (file.starts_with("/")) { file } else { norm_path(dir_of_path(d.path) + "/" + file) };
                let got = source_read(target);
                if (got != none) {
                    let hit = nav.find_decl_named(scope.index_src(got!, target), name);
                    if (hit != none) {
                        let hd = hit!;
                        return some({ path: target, line: hd.line, ch: hd.ch, dcl: hd, cross: true });
                    };
                };
            };
        };
    };
    if (is_some(here)) {
        let dc: IdxDecl = here !;
        out = some({ path: d.path, line: dc.line, ch: dc.ch, dcl: dc, cross: false });
    } else {
        let x = xref_of(st, d);
        if is_some(x) {
            let pr: Prepared = x !;
            // The spliced index spells a member EITHER WAY, and which one exists is
            // what says which kind of import this was:
            //
            //   `bn.NLIMB`   a module imported BY NAME keeps its namespace, so the
            //                spliced top level holds `bn.NLIMB`. This is the shape
            //                `examples/bignum` uses -- `bn` is not a std unit, it is
            //                the file next to it, so std_resolve finds it and
            //                rename keeps the qualifier.
            //   `NLIMB`      a module imported BY PATH is flattened by strip_ns, so
            //                the spliced top level holds the bare name. That is the
            //                shape t015_xref pins.
            //
            // Only the first spelling was looked up, so `bn.NLIMB` found nothing:
            // no go-to-definition, and a hover with no declaration under the type.
            // Both are tried, qualified first because a module member is the case
            // that was broken.
            let key = name;
            if (member && mod_of != "" && key != mod_of + "." + name) { key = mod_of + "." + name; };
            let ln = pr.lines[key];
            if (!is_some(ln) && key != name) {
                key = name;
                ln = pr.lines[name];
            };
            if is_some(ln) {
                let tg = pr.files[key];
                let target = tg !;
                // A field has no declaration in the module namespace.
                if member && target == d.path { return none }
                let got = source_read(target);
                if is_some(got) {
                    let ttext = got !;
                    let tidx = scope.index_src(ttext, target);
                    let hit = nav.find_decl_named(tidx, name);
                    if (is_some(hit)) {
                        let hd: IdxDecl = hit !;
                        out = some({ path: target, line: hd.line, ch: hd.ch, dcl: hd, cross: true });
                    };
                };
            };
        };
    };
    // 3. a member of a std LIBRARY unit (`math.exp`): the unit is linked from
    //    the std pack, not spliced, so neither index above holds it and the pack
    //    carries types but no source. Its source file, when one is on disk (a
    //    checkout, or std/ beside the server: native.std_lib_path), gives the
    //    position, the signature as written and the doc comment. With none, hover
    //    still shows the checker's type for the expression.
    if (!is_some(out) && member && mod_of != "" && name_in_list(std_unit_names(), mod_of)) {
        let target = std_lib_path(mod_of);
        if (target != "") {
            let got = source_read(target);
            if is_some(got) {
                let ttext = got !;
                let tidx = scope.index_src(ttext, target);
                let hit = nav.find_decl_named(tidx, name);
                if (is_some(hit)) {
                    let hd: IdxDecl = hit !;
                    out = some({ path: target, line: hd.line, ch: hd.ch, dcl: hd, cross: true });
                };
            };
        };
    };
    out
}

def name_in_list(xs: [str], n: str) -> bool {
    let found = false;
    foreach (x in xs) { if (x == n) { found = true; } };
    found
}

// What hover shows for a declaration: its signature as written, then the
// comment above it. Markdown, because that is what the protocol asks for and
// what an editor renders -- a fenced code block for the signature so the
// parentheses and the colon survive, and the doc comment as prose beneath.
def detail_with_promises(detail: str, eff: long) -> str {
    let desc = parser.promise_desc(eff);
    if (desc == "") { return detail; };
    detail + "  [" + desc + "]"
};

def hover_text(dcl: IdxDecl) -> str {
    let sig = dcl.name;
    if (dcl.detail != "") { sig = sig + dcl.detail; };
    let md = "```y\n" + sig + "\n```";
    if (dcl.doc != "") { md = md + "\n\n" + dcl.doc; };
    md
}

// A hover for something that is not a declaration: the same shape, over a
// signature string.
def hover_msg(id: json.Val, w: Hit, md: str) -> str {
    let contents = json.obj();
    contents["kind"] = json.str("markdown");
    contents["value"] = json.str(md);
    let r = json.obj();
    r["contents"] = json.object(contents);
    let wr = json.obj();
    wr["start"] = lsp_pos(w.line, w.ch);
    wr["end"] = lsp_pos(w.line, w.ch + len(w.name));
    r["range"] = json.object(wr);
    result_msg(id, json.object(r))
}

// Is `off` (a byte offset) sitting just after a `.`?
//
// The signal a member position gives without a type checker: `s.split` and
// `x.len` are the same shape. It cannot say WHICH members belong -- a record's
// fields and a string's methods are indistinguishable from the text -- so the
// callers use it only to offer the members they CAN answer for, and both say in
// their result what the answer is. Spaces and tabs are skipped so `s . trim`
// works; a newline stops the walk, because `.` at the end of one line and a
// name at the start of the next is not a member access in any language anyone
// writes.
// Is `off` the member position -- the character just after a `.`, or the `.`
// itself?
//
// Both, because `off` is where the word being typed STARTS, and with nothing typed
// after the dot that is the dot's own offset. Looking only one character back then
// finds the `z` of `z.` and answers "not a member position", so the request fell
// through to the NAME list and `z.` offered every name in the file. The two cases
// are the same position; a cursor on the dot and a cursor after it differ by one
// keystroke of nothing.
def after_dot(text: str, off: long) -> bool {
    let out = false;
    if (off >= 0 && off < len(text) && byte_at(text, off) == 46) { out = true; };
    if (!out) {
        let i = off;
        while (i > 0) {
            let c = byte_at(text, i - 1);
            if (c == 32 || c == 9) { i = i - 1; }
            else {
                if (c == 46) { out = true; };
                i = 0;
            };
        };
    };
    out
}

// textDocument/hover: the declaration under the cursor, as text.
//
// `null` when the cursor is not on a name this file declares. Stage A does not
// resolve through imports or into std, so hovering a name from another file
// honestly shows nothing rather than showing this file's same-named local.
// Look up only the initializer indexed at this declaration. A mapped
// address computed at run time has no editor-side value.
def layout_base(st: State, d: Doc, name: Hit) -> long? {
    let idx = doc_scope(d);
    let found = nav.resolve_decl(nav.by_name(idx), idx, name.name, name.line, name.ch);
    if found == none { return none }
    let x = xref_of(st, d);
    if x == none { return none }
    let sl = xref.indexed_line(x!.mine, found!.line + 1);
    if sl <= 0 { return none }
    types.mmio_base_at(sl, pos.from_lsp(d.text, found!.line, found!.ch))
}

def do_hover(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let u = word_under(st, p);
    let h: Hit? = u.hit;
    let answer = json.nul();
    // R4.1 asks for the type of the EXPRESSION under the cursor, and an
    // expression is not always a name: a literal, an operator, a call's `(`. The
    // word-at-the-cursor lookup only finds identifiers, so a hover on `1 + 2`'s
    // `1` found nothing and answered null -- which is the one case where a person
    // most wants the type.
    //
    // So with no word, the type is asked for at the REQUESTED position instead.
    // The answer carries no `range`, which the protocol allows: there is no word
    // to underline.
    if (h == none) {
        let gd0 = doc_get(st, str_field(field_of(p, "textDocument"), "uri"));
        if is_some(gd0) {
            let d0 = gd0!;
            let at0 = request_position(p);
            let col0 = pos.from_lsp(d0.text, at0.line, at0.character);
            let off0 = scan.off_at(d0.text, pos.src_line(at0.line), col0);
            if off0 >= 0 {
                for sp0 in doc_spans(d0) {
                    if sp0.kind == scan.K_contextual && off0 >= sp0.off && off0 <= sp0.end {
                        let kw0 = d0.text[sp0.off:sp0.end];
                        let info0 = builtinhelp.builtin_help(kw0);
                        let help = kw0 == "value" || kw0 == "get" || kw0 == "set" ? builtinhelp.keyword_doc(kw0) : info0.doc;
                        if info0.signature != "" || help != "" {
                            let p0 = pos.to_lsp(d0.text, sp0.line, sp0.col);
                            let hw: Hit = { name: kw0, off: sp0.off, end: sp0.end, line: p0.line, ch: p0.character };
                            let sig = info0.signature == "" ? kw0 : info0.signature;
                            return hover_msg(id, hw, "```y\n" + sig + "\n```" + (help == "" ? "" : "\n\n" + help))
                        }
                        break
                    }
                }
            }
            let ty0 = inferred_at(st, d0, at0.line, at0.character);
            if (ty0 != "") {
                let c0 = json.obj();
                c0["kind"] = json.str("markdown");
                c0["value"] = json.str("```y\n" + ty0 + "\n```");
                let r0 = json.obj();
                r0["contents"] = json.object(c0);
                return result_msg(id, json.object(r0));
            };
        };
        return result_msg(id, json.nul());
    };
    if (u.text != "") {
        let w: Hit = h !;
        let gd = doc_get(st, str_field(field_of(p, "textDocument"), "uri"));
        // An array's own method, before a string method of the same name
        // or a function that happens to have it.
        if after_dot(u.text, w.off) && gd != none {
            let spans = doc_spans(gd!);
            let receiver = type_of_object(st, gd!, w.line, object_col(u.text, spans, w.off), w.off);
            if let some(pr) = xref_of(st, gd!) {
                let sl = xref.indexed_line(pr.mine, w.line + 1);
                let method = method_at(sl, pos.from_lsp(u.text, w.line, w.ch));
                if parser.accessor_kind(method) != "" {
                    let ft = types.bind_type(method);
                    if ft.k == K.tfunc && len((ft as TFunc).args) > 0 { receiver = (ft as TFunc).args[0] }
                }
                if let some(prop) = types.property_of(receiver, w.name, sl) {
                    let target = method != "" ? method : prop.getter != "" ? prop.getter : prop.setter;
                    let wh = method_where(gd!, doc_scope(gd!), pr, target);
                    let prose = wh == none || wh!.dcl.doc == "" ? "" : "\n\n" + wh!.dcl.doc;
                    return hover_msg(id, w, "```y\n" + w.name + ": " + serve_property_detail(prop) + "\n```" + prose)
                }
            }
            if types.pack_of(receiver).k == K.tpack {
                let hit = object_hit(u.text, spans, w.off);
                let addr = receiver.k == K.tmmio && hit != none ? layout_base(st, gd!, hit!) : none;
                let layout = layouts.layout_description(receiver, w.name, addr);
                if layout != "" { return hover_msg(id, w, "```y\n" + layout + "\n```") }
            }
            if let some(m) = arrays.intrinsic_member(receiver, w.name) {
                let head = m.property ? m.name + ": " + m.signature : m.signature;
                return hover_msg(id, w, "```y\n" + head + "\n```\n\n" + m.doc)
            }
            let known = receiver.k != K.tnone && receiver.k != K.tunk;
            let owner = known ? none_type() : enum_object(st, gd!, w.off);
            for m in (known ? enums.enum_values(receiver) : enums.enum_statics(owner)) {
                if m.name != w.name || m.doc == "" { continue }
                let shown = m.method ? m.detail : (m.doc.starts_with("A case") ? tstr(owner) + "." : "") + m.name + (m.detail.starts_with("{") ? " " + m.detail : m.doc.starts_with("A case") ? "" : ": " + m.detail);
                return hover_msg(id, w, "```y\n" + shown + "\n```\n\n" + m.doc)
            }
        }
        // A receiver declaration or callable field can have the same
        // spelling as a string intrinsic. A typed callee takes precedence.
        if (after_dot(u.text, w.off) && strm.is_method(w.name)) {
            if (gd == none || type_at(st, gd!, w.line, w.ch).k != K.tfunc) {
                return hover_msg(id, w, "```y\n" + strm.sig(w.name) + "\n```\n\nstring method");
            };
        };
        let found: Where? = none;
        if (is_some(gd)) {
            // A named argument is the callee's parameter, never a caller
            // variable that happens to have the same spelling.
            let doc = gd !;
            let prepared = xref_of(st, doc);
            if (prepared != none) {
                let sl = xref.indexed_line(prepared!.mine, w.line + 1);
                let col = pos.from_lsp(doc.text, w.line, w.ch);
                if (sl > 0 && argbind.arg_is_label(sl, col)) {
                    let ty = expr_type(sl, col);
                    if (ty.k == K.tunk) { return result_msg(id, json.nul()); };
                    return hover_msg(id, w, "```y\n" + w.name + ": " + tstr(ty) + "\n```");
                };
            };
            let at2 = request_position(p);
            found = resolve_name(st, gd !, w.name, after_dot(u.text, w.off), at2.line,
                w.ch,
                member_object_name(u.text, doc_spans(doc), w.off));
        };
        if gd != none && !after_dot(u.text, w.off) {
            let doc = gd!;
            let t = type_at(st, doc, w.line, w.ch);
            let key = "";
            if found != none && found!.dcl.kind == scope.D_PROPERTY && t.k == K.tfunc && len((t as TFunc).args) > 0 {
                let sl = xref.indexed_line(xref_of(st, doc)!.mine, w.line + 1);
                if let some(prop) = types.property_of((t as TFunc).args[0], w.name, sl) {
                    return hover_msg(id, w, hover_text({ ...found!.dcl, detail: ": " + serve_property_detail(prop) }))
                }
            }
            if t.k == K.tunk {
                let owner = layouts.layout_named(layouts.field_owner_name(u.text, doc_spans(doc), w.off));
                if types.pack_of(owner).k == K.tpack {
                    t = owner;
                    key = w.name;
                    found = none
                }
            }
            if found != none && found!.dcl.kind == scope.D_TYPE { t = layouts.layout_named(w.name) }
            if types.pack_of(t).k == K.tpack {
                let addr = t.k == K.tmmio ? layout_base(st, doc, w) : none;
                let layout = layouts.layout_description(t, key, addr);
                if layout != "" {
                    let details = found == none || found!.dcl.doc == "" ? "" : "\n\n" + found!.dcl.doc;
                    return hover_msg(id, w, "```y\n" + (key == "" ? w.name + ": " : "") + layout + "\n```" + details)
                }
            }
        }
        let ty = "";
        if (is_some(gd)) { ty = inferred_at(st, gd !, w.line, w.ch); };
        if found == none && after_dot(u.text, w.off) && gd != none {
            let sig = module_member_sig(st, gd!, w.off, w.name);
            if sig != "" { return hover_msg(id, w, "```y\n" + sig + "\n```") }
        }
        if found == none && !after_dot(u.text, w.off) && (w.name != "type" || (w.off + 4 < len(u.text) && u.text[w.off + 4] == '(')) {
            let info = builtinhelp.builtin_help(w.name);
            if info.signature != "" {
                let inferred = if ty != "" && info.signature.ends_with("-> T") { "```y\n" + ty + "\n```\n\n" } else { "" };
                return hover_msg(id, w, inferred + "```y\n" + info.signature + "\n```" + (info.doc == "" ? "" : "\n\n" + info.doc))
            }
        }
        // The TYPE first, because that is what R4.1 asks for and what a person
        // hovering an expression wants -- and because a type is an answer on its
        // own. A record's FIELD has a type and no binding at all (a field is not
        // a name the program binds, so there is nothing for the index to find),
        // and the first version of this only asked inside `if (is_some(found))`,
        // so hovering `p.a` showed nothing at all even though the checker had the
        // answer. The declaration, when there is one, goes underneath.
        if (ty != "" || is_some(found)) {
            let body = ty;
            if (is_some(found)) {
                let wh: Where = found !;
                let hdcl = wh.dcl;
                if ((hdcl.kind == scope.D_DEF || hdcl.kind == scope.D_METHOD) && is_some(gd)) {
                    let pr = xref_of(st, gd !);
                    if (pr != none) {
                        let sl = if (hdcl.file == (gd !).path) { xref.indexed_line(pr!.mine, hdcl.line + 1) }
                            else { pr!.lines[hdcl.name] ?? 0 };
                        let eff = pr!.promises[sl] ?? 0;
                        if (eff != 0) { hdcl = { ...hdcl, detail: detail_with_promises(hdcl.detail, eff) }; };
                    };
                };
                let sig = hover_text(hdcl);
                // The type line is for what the declaration does NOT already say: a
                // `let` has no annotation, a record field has no declaration at all,
                // a literal has neither. A def or a parameter's declaration IS its
                // signature, so printing the type above it says the same thing twice
                // -- and when they were read together it was worse than twice, because
                // `mk` showed the record its CALL returns.
                let says_type = index_of(sig, "->") >= 0 || (ty != "" && sig.starts_with("```y\n" + w.name + ": " + ty));
                if (body == "" || says_type) { body = sig; }
                else { body = "```y\n" + body + "\n```\n\n" + sig; };
            };
            let contents = json.obj();
            contents["kind"] = json.str("markdown");
            contents["value"] = json.str(body);
            let r = json.obj();
            r["contents"] = json.object(contents);
            // The range of the WORD, not of the declaration it resolves to: the
            // client underlines what the mouse is on. The end is the name's
            // length in UTF-16 units, which for an identifier is its byte
            // length -- a Y identifier is ASCII by the grammar (word characters
            // are letters, digits and _), so the two cannot differ here.
            let wr = json.obj();
            wr["start"] = lsp_pos(w.line, w.ch);
            wr["end"] = lsp_pos(w.line, w.ch + len(w.name));
            r["range"] = json.object(wr);
            answer = json.object(r);
        };
    };
    result_msg(id, answer)
}

// textDocument/completion: the names visible at the cursor, plus the builtins.
//
// triggerCharacters "." and "_" so an editor asks without the user pressing
// anything, and `isIncomplete: true` because Stage A's list is genuinely
// partial -- it has no imported module's members and no string methods. That
// flag is the protocol's way of saying "ask me again as the user types", which
// is exactly right here, and it is also why the client keeps calling us
// instead of filtering its own copy once and stopping.
def do_completion(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let uri = str_field(field_of(p, "textDocument"), "uri");
    let got = doc_get(st, uri);
    let items: [json.Val] = [];
    if is_some(got) {
        let d: Doc = got !;
        let at = request_position(p);
        let sps = doc_spans(d);
        let col = pos.from_lsp(d.text, at.line, at.character);
        let off = scan.off_at(d.text, pos.src_line(at.line), col);
        let prefix = "";
        let word_start = off;
        if (off >= 0) {
            // The word being typed, so the list can be filtered by what is
            // already there. Read from the BUFFER rather than from the word
            // under the cursor: the cursor is at the END of what has been
            // typed, and nav.ident_at is inclusive of that end, so the half
            // finished identifier is the thing to filter on.
            let w = nav.ident_at(sps, d.text, off);
            if (w != none) {
                let h: Hit = w !;
                word_start = h.off;
                if (off >= h.off) { prefix = d.text[h.off:off]; };
            };
        };
        // After a `.` the answer is MEMBERS, not names, and the two lists are not
        // mixed: a completion list that offers `print` after a dot is worse than
        // one that offers nothing, because the user reads it as "these are the
        // things you can put here".
        //
        // Which members depends on the type of the expression before the dot, and
        // with 9.2 A2 that type is the CHECKER's, not a guess: a record offers its
        // own fields, only a `str` offers the string methods (strm.matching, also
        // the compiler's table) and an array offers its own. Anything else -- a number, a
        // type the checker could not resolve -- offers nothing, which is the honest
        // answer and what `isIncomplete` then covers.
        // `after_member` and not a bare `if`, because the member list and the NAME
        // list are alternatives and must not both run. An earlier version of this
        // had the member branch set a flag and let the name branch test it, which
        // meant a STRING (whose fields are none, so the flag stayed false) got the
        // string methods AND every name in scope -- 77 items where there are 26,
        // and `print` after a dot, which is the thing this comment above exists to
        // prevent.
        let imp_ctx = serve_import_context(d.text, sps, word_start);
        let after_member = after_dot(d.text, word_start);
        let members_done = false;
        if (imp_ctx.active) {
            if (imp_ctx.selected_mod != "") {
                let parameters: { str => [str] } = {};
                let dummy: IdxDecl = { name: imp_ctx.selected_mod, kind: scope.D_IMPORT, file: d.path, line: 0, ch: 0, end_line: 0, end_ch: 0, detail: imp_ctx.from_path, doc: "", depth: 0, scope_start: -1, scope_end: -1, order: 0 };
                let mods = module_exports(st, d, imp_ctx.selected_mod, dummy, parameters);
                let seen_imp: { str => bool } = {};
                for one in mods {
                    let nm = module_label(one.name, imp_ctx.selected_mod);
                    if nm != "" && !(nm in seen_imp) && nm.starts_with(prefix) {
                        seen_imp[nm] = true;
                        let det = one.typ.k != K.tunk ? tstr(one.typ) : "";
                        items += module_item(nm, det, parameters)
                    }
                }
                serve_append_mod_extras(st, d, imp_ctx.selected_mod, prefix, seen_imp, items)
            } else {
                for mname in user_std_lib_names() {
                    if mname.starts_with(prefix) { items += serve_mod_name_item(mname) }
                }
            }
        } else if (after_member) {
            let ooff = word_start;
            let ocol = object_col(d.text, sps, ooff);
            let obj = type_of_object(st, d, at.line, ocol, ooff);
            let otype = types.unfold(obj).k;
            // The name of an enum, or a value of one.
            let owner = otype == K.tnone || otype == K.tunk ? enum_object(st, d, ooff) : none_type();
            for m in (owner.k != K.tnone ? enums.enum_statics(owner) : enums.enum_values(obj)) {
                if m.name.starts_with(prefix) { items += enum_item(m) }
            }
            if owner.k != K.tnone { members_done = true }
            if (otype != K.tnone && otype != K.tunk) {
                let indexed = xref_of(st, d);
                if (indexed != none) {
                    let sl = xref.indexed_line(indexed!.mine, at.line + 1);
                    foreach (m in method_choices(obj, sl)) {
                        if m.name.starts_with(prefix) {
                            if let some(prop) = types.property_of(obj, m.name, sl) {
                                items += field_item(m.name, serve_property_detail(prop), 10)
                            } else { items += method_item(m.name, tstr(m.typ)) }
                        }
                    };
                };
            };
            let layout = types.pack_of(obj);
            if layout.k == K.tpack && types.pack_bad(layout) == "" {
                for f in (layout as TPack).fields {
                    if f.name != "_" && f.name.starts_with(prefix) { items += field_item(f.name, layouts.field_detail(layout, f)) }
                }
                members_done = true
            }
            if (otype == K.trec) {
                let flds = record_fields(types.unfold(obj));
                if (len(flds) > 0) {
                    foreach (f in flds) {
                        let nm = field_name(f);
                        if (prefix == "" || (len(nm) >= len(prefix) && nm[:len(prefix)] == prefix)) {
                            items += field_item(nm, field_type(f));
                        };
                    };
                    members_done = true;
                };
            };
            if (otype == K.tunion && !types.of_enum(types.unfold(obj)) && types.try_parts(types.unfold(obj)).err.k == K.tnone) {
                let common = serve_union_fields(types.unfold(obj));
                if len(common) > 0 {
                    for f in common {
                        if f.name.starts_with(prefix) { items += field_item(f.name, tstr(f.typ)) }
                    }
                    members_done = true
                }
            }
            if otype in [K.tarr, K.tarrfix, K.tview, K.twork, K.tmap, K.tset, K.tshape] || (otype == K.tunion && types.try_parts(types.unfold(obj)).err.k != K.tnone) {
                if otype in [K.tarr, K.tarrfix, K.tview] && "length".starts_with(prefix) { items += field_item("length", "long"); };
                foreach (m in arrays.intrinsic_members(obj)) {
                    if (m.name.starts_with(prefix)) {
                        if m.property { items += field_item(m.name, m.signature); }
                        else { items += method_item(m.name, m.signature, m.doc); }
                    };
                };
                members_done = true;
            };
            if (!members_done) {
                let parameters: { str => [str] } = {};
                let mods = module_members(st, d, ooff, parameters);
                let obj_name = member_object_name(d.text, sps, ooff);
                let idx_m = doc_scope(d);
                let real_mod = if obj_name in idx_m.imports { idx_m.imports[obj_name]!.name } else { "" };
                let seen_mod: { str => bool } = {};
                if (len(mods) > 0) {
                    let mi = 0;
                    while (mi < len(mods)) {
                        let one: Sym = mods[mi];
                        let nm = module_label(one.name, obj_name);
                        if (nm != "" && !(nm in seen_mod) && (prefix == "" || (len(nm) >= len(prefix) && nm[:len(prefix)] == prefix))) {
                            seen_mod[nm] = true;
                            let det = "";
                            if (one.typ.k != K.tunk) { det = tstr(one.typ); };
                            items += module_item(nm, det, parameters);
                        };
                        mi = mi + 1;
                    };
                    members_done = true;
                };
                if real_mod != "" {
                    let before_n = len(items);
                    serve_append_mod_extras(st, d, real_mod, prefix, seen_mod, items);
                    if len(items) > before_n { members_done = true }
                }
            };
            if (!members_done && (otype == K.tstr || otype == K.tnone)) {
                foreach (m in strm.matching(prefix)) { items += method_item(m, strm.sig(m)); };
                if otype == K.tstr && "length".starts_with(prefix) { items += field_item("length", "long"); };
            };
        } else {
            // In a pattern, the cases of the value's enum come without its name.
            let subject = enums.pattern_subject(d.text, sps, word_start);
            if subject > 0 {
                for m in enums.enum_cases(enums.enum_of(value_before(st, d, subject))) {
                    if m.name.starts_with(prefix) { items += enum_item(m) }
                }
            }
            let idx = doc_scope(d);
            let here = nav.with_prefix(nav.visible(idx, at.line, at.character), prefix);
            let seen: { str => bool } = {};
            foreach (dcl in here) { seen[dcl.name] = true; items += completion_item(dcl); };
            let bnames = intrinsic_names() + "readline" + "type";
            foreach (b in bnames) {
                let typable = index_of(b, "$") < 0 && b[:1] != "#";
                if (typable && !(b in seen) && (prefix == "" || (len(b) >= len(prefix) && b[:len(prefix)] == prefix))) {
                    seen[b] = true;
                    items += builtin_item(b);
                };
            };
            for ty in parser.type_word_names() + parser.result_type_names() {
                if !(ty in seen) && ty.starts_with(prefix) {
                    seen[ty] = true;
                    items += serve_type_item(ty)
                }
            }
            for kw in langschema.RESERVED_WORDS + langschema.CONTEXTUAL_WORDS {
                if !(kw in seen) && kw.starts_with(prefix) {
                    seen[kw] = true;
                    items += serve_keyword_item(kw)
                }
            }
        };
        // TextEdit requires both the insertion text and its UTF-16 range.
        let replace = json.obj();
        replace["start"] = lsp_pos(at.line, at.character - len(prefix));
        replace["end"] = lsp_pos(at.line, at.character);
        for item in items {
            let edit = members_of(field_of(members_of(item), "textEdit"));
            edit["range"] = json.object(replace);
        }
    };
    let r = json.obj();
    r["isIncomplete"] = json.boolean(true);
    r["items"] = json.array(items);
    result_msg(id, json.object(r))
}

// The type of the object of a member access, by the object NAME.
//
// Two places to ask, and the second is the one that matters while a line is being
// typed. `z.` on a line of its own does not parse -- there is no name after the dot
// -- so nothing is indexed at that position and the first question answers "nothing
// here". The DECLARATION is not mid-edit, though: `let z = { z: 1 };` typechecks,
// and its type is recorded at the name's own position (Decl.nline/ncol, §9.2 A5).
//
// So: ask at the use, and if the checker has nothing, resolve the name through the
// scope index and ask at the declaration. Both answers come from the checker; the
// second is a position, not a re-derivation.
//
// `off` is the object's byte offset (from `object_col`) and `ocol` its character,
// because the two functions need different ones and a caller that has to convert
// between them is a caller that will eventually forget.
def serve_union_fields(u: Type) -> [Field] {
    let out: [Field] = [];
    let ms = types.union_parts(u);
    if len(ms) == 0 { return out }
    let first = types.unfold(ms[0]);
    if first.k != K.trec { return out }
    for f in (first as TRec).fields {
        let ok = true;
        for j in 1..len(ms) {
            let m = types.unfold(ms[j]);
            if m.k != K.trec || !(m as TRec).fields.some(g => g.name == f.name && types.teq(f.typ, g.typ)) {
                ok = false;
                break
            }
        }
        if ok { out += f }
    }
    out
}

def serve_field_type(parent: Type, key: str) -> Type {
    let u = types.unfold(parent);
    if u.k == K.tnone || u.k == K.tunk { return none_type() }
    if u.k == K.trec {
        for f in (u as TRec).fields { if f.name == key { return f.typ } }
    }
    let pk = types.pack_of(u);
    if pk.k == K.tpack {
        for f in (pk as TPack).fields { if f.name == key { return f.typ } }
    }
    if u.k == K.tunion {
        for f in serve_union_fields(u) { if f.name == key { return f.typ } }
    }
    if key == "length" && u.k in [K.tarr, K.tarrfix, K.tview, K.tstr, K.tmap, K.tset] {
        return type_node({ k: K.tlong })
    }
    if key == "code" && u.k == K.tshape { return type_node({ k: K.tlong }) }
    if key == "ptr" && u.k == K.tarr { return type_node({ k: K.tptr, to: (u as TOf).of }) }
    if key == "ptr" && u.k == K.tarrfix { return type_node({ k: K.tptr, to: (u as TFix).of }) }
    none_type()
}

def serve_type_of_object_go(st: State, d: Doc, line: long, ocol: long, off: long, depth: long) -> Type {
    let out: Type = none_type();
    if (ocol >= 0) {
        out = type_at(st, d, line, ocol);
        if (out.k == K.tunk && depth < 8) {
            let sps = doc_spans(d);
            let hit = object_hit(d.text, sps, off);
            if hit != none && before_dot_col(d.text, hit!.line, hit!.ch) >= 0 {
                let pcol = object_col(d.text, sps, hit!.off);
                let parent = self(st, d, hit!.line, pcol, hit!.off, depth + 1);
                out = serve_field_type(parent, hit!.name);
                if out.k == K.tnone {
                    if let some(pr) = xref_of(st, d) {
                        let sl = xref.indexed_line(pr.mine, hit!.line + 1);
                        if let some(prop) = types.property_of(parent, hit!.name, sl) {
                            if prop.getter != "" { out = prop.typ }
                        }
                    }
                }
            } else {
                out = type_at_decl(st, d, off);
            }
        };
        if (out.k == K.tunk) { out = none_type(); };
    };
    out
}

def type_of_object(st: State, d: Doc, line: long, ocol: long, off: long) -> Type {
    serve_type_of_object_go(st, d, line, ocol, off, 0)
}

// The enum named before the dot at `off`: `Color.`, `C.` for `type C = Color`,
// or `shapes.Color.`.
def enum_object(st: State, d: Doc, off: long) -> Type {
    if xref_of(st, d) == none { return none_type() }
    let hit = object_hit(d.text, doc_spans(d), off);
    if hit == none { return none_type() }
    enums.enum_type(hit!.name)
}

// The type of the value that ends just before `off`: a name or a field.
def value_before(st: State, d: Doc, off: long) -> Type {
    let hit = object_hit(d.text, doc_spans(d), off);
    if hit == none { return none_type() }
    let dot = before_dot_col(d.text, hit!.line, hit!.ch);
    if dot < 0 { return type_of_object(st, d, hit!.line, hit!.ch, off) }
    type_at(st, d, hit!.line, dot)
}

def type_at_decl(st: State, d: Doc, off: long) -> Type {
    let out: Type = none_type();
    let idx = doc_scope(d);
    let w = object_hit(d.text, doc_spans(d), off);
    if (is_some(w)) {
        let hit: Hit = w !;
        let found = nav.resolve_decl(nav.by_name(idx), idx, hit.name, hit.line, hit.ch);
        if (is_some(found)) {
            let dc: IdxDecl = found !;
            let x = xref_of(st, d);
            if (is_some(x)) {
                let pr: Prepared = x !;
                let sl = xref.indexed_line(pr.mine, dc.line + 1);
                if (sl > 0) {
                    let t = expr_type(sl, pos.from_lsp(d.text, dc.line, dc.ch));
                    if (t.k != K.tunk) { out = t; };
                };
            };
        };
    };
    out
}

// The names a MODULE at (line, col) offers, or an empty list when it is not a
// module -- which is the answer that has to be right, because the alternative is
// offering a `str`'s methods for something that is not a `str`.
// `off` is the object's BYTE OFFSET, the same one `object_col` was handed.
def module_members(st: State, d: Doc, off: long, parameters: { str => [str] }) -> [Sym] {
    let out: [Sym] = [];
    if (off > 0) {
        let idx = doc_scope(d);
        let w = object_hit(d.text, doc_spans(d), off);
        if is_some(w) {
            let hit: Hit = w !;
            // `resolve_decl`, not `decl_at`: the object of `helper.` is a USE of
            // the import binding, not the import statement itself, so asking "is
            // this token some declaration's own name" cannot match. Asking what the
            // name resolves to HERE is the question, and the import is visible at
            // the point of use.
            let found = nav.resolve_decl(nav.by_name(idx), idx, hit.name, hit.line, hit.ch);
            if (is_some(found)) {
                let dc: IdxDecl = found !;
                if (dc.kind == scope.D_IMPORT) {
                    let spec = idx.imports[hit.name]!;
                    out = module_exports(st, d, spec.name, dc, parameters);
                };
            };
        };
    };
    out
}

// One module's member names.
//
// Three sources, and the order matters: the most complete answer wins, and a
// partial list is worse than none because a completion list is read as "these are
// the things you can put here".
//
//  1. the linked unit's `exports` -- every name it binds, with its label and type.
//     Complete, and the compiler's own answer, when the unit was linked at all.
//  2. the spliced top level, filtered to the names whose ORIGIN FILE is the
//     module's. `Prepared.files` maps each spliced name to the file it came from,
//     so this is exact rather than a guess -- but it needs the module's file.
//
// Getting that file is the part `import math;` makes awkward: a std unit is named,
// not pathed, so the import statement carries no path to resolve. And a std unit
// resolved from a BUFFER's directory is often not linked at all -- `nr.std` for a
// buffer outside the compiler tree comes back as just `str,rt` -- which is why
// `math.` had nothing to offer and fell through to the string methods.
//
// So the file is found by its BASENAME: a module is named after its file, which is
// the same rule `ytest check-names` polices because `strip_ns` rewrites any
// `name.field` as a module reference. `math` -> `math.y`, `helper` -> `helper.y`.
// It is a text match on a real path, and when two modules share a basename in one
// buffer the first is taken -- which is stated rather than pretended away, and is
// the only case here that is not exact.
def module_exports(st: State, d: Doc, modname: str, dc: IdxDecl, parameters: { str => [str] }) -> [Sym] {
    let out: [Sym] = [];
    let x = xref_of(st, d);
    if is_some(x) {
        let pr: Prepared = x !;
        let us = pr.units;
        if !us.some(u => u.name == modname) && name_in_list(std_unit_names(), modname) {
            us = std_units([modname], st.pack, none)
        }
        let ui = 0;
        while (ui < len(us) && len(out) == 0) {
            let u = us[ui];
            if (u.name == modname) {
                foreach (sig in u.dfl) {
                    let name = module_label(sig.name, modname);
                    if len(sig.params) > 0 && (name == sig.name || !(name in parameters)) { parameters[name] = sig.params }
                };
                let es = u.exports;
                for e in es {
                    if e.name.contains("$over") || e.name.contains("$shadow") || e.name.contains("#convert#") || e.name.ends_with("#new") { continue }
                    let key = method_key(e.name);
                    if key == "" || !es.some(other => other.name == key) { out += e }
                }
            };
            ui = ui + 1;
        };
        if (len(out) == 0) {
            // A path import states its own target, which is better than a basename
            // match and is used when there is one.
            let want = "";
            if (dc.detail != "") { want = resolve_import_path(d, dc.detail); };
            // A PATH import's target identifies the file outright (`helper` ->
            // `.../helper.y`), and a NAMED one identifies it by its basename
            // (`math` -> `math.y`), so both are set and pass 2 can use the second.
            let want_base = "";
            if (want != "") { want_base = basename_of(want); }
            else { want_base = modname + ".y"; };
            // Every name is collected, not the first match: the loop condition used
            // to test `len(out) == 0` as well, so it stopped after ONE member and
            // `helper.` offered `twice` and not `TOP` -- which reads as "this module
            // has one member" rather than as the bug it is.
            //
            // Three passes, and WHICH ONE runs is the whole of it.
            //
            // Pass 1, when the import stated its own target: an exact file match and
            // nothing else. A buffer with two imports used to mix them -- `helper.`
            // offered `thing`, `CONST` AND `math.min`, `math.max`, ... -- because
            // the old test was "any file that is not the buffer's own", which is
            // true for every imported module at once. Offering another module's
            // members is the specific thing this branch exists to prevent, and it
            // was doing it.
            //
            // Pass 2, when it did not -- a std unit is NAMED, not pathed, so there is
            // no target to match. Its file's BASENAME is then the identifier, because
            // a module is named after its file: `math` -> `math.y`. That is exact
            // too, and it is what keeps a buffer's two modules apart.
            //
            // Pass 3, the guess, only when the first two found nothing: every name
            // from a file that is not the buffer's own. Reached only when nothing
            // matched by name, and it can return another module's members -- so it is
            // the last resort rather than the first, which is the whole difference
            // between "usually right" and "right unless you have two imports".
            let pass = 0;
            let got = 0;
            while (pass < 3 && got == 0) {
                let i = 0;
                while (i < len(pr.names)) {
                    let nm = pr.names[i];
                    let f = pr.files[nm];
                    if (is_some(f)) {
                        let fp = f !;
                        let mine = pr.self_path;
                        let take = false;
                        if (pass == 0) { take = want != "" && fp == want; }
                        else if (pass == 1) { take = want_base != "" && basename_of(fp) == want_base; }
                        else { take = fp != mine; };
                        if (take) {
                            // A NAME with no TYPE, deliberately: this is the path
                            // taken when the module was never linked as a unit, so
                            // there is no `Sym` and no type to print. A `tunk`
                            // rendered as "<missing annotation>" would be a type the
                            // compiler never gave us, and the item simply has no
                            // `detail` instead.
                            out += { name: module_label(nm, modname), label: "", typ: t_unk() };
                            got = got + 1;
                        };
                    };
                    i = i + 1;
                };
                pass = pass + 1;
            };
        };
    };
    out
}

// A path's file name, with no directory: `helper.y` from `/tmp/ws/helper.y`.
def basename_of(p: str) -> str {
    let cut = last_index_of(p, "/");
    let out = p;
    if (cut >= 0) { out = p[cut + 1:len(p)]; };
    out
}

// A path's directory, with no State: the import's own path is all this needs, and
// threading the server state through to answer "what is next to this file" would
// be a dependency this does not have.
def dir_of_path(p: str) -> str {
    let cut = last_index_of(p, "/");
    if (cut < 0) { "" } else { p[0:cut] }
}

// An `import`'s target, resolved against the importing file's directory.
def resolve_import_path(d: Doc, target: str) -> str {
    let out = target;
    if (len(target) > 0 && target[0:1] == ".") {
        out = norm_path(dir_of_path(d.path) + "/" + target);
    };
    out
}

// What the user types after a `.` for a member the spliced index spells QUALIFIED.
//
// A std unit's declarations keep their `math.` prefix through the splice -- which
// is the compiler's own naming and not something to argue with -- so offering the
// index's spelling verbatim would insert `math.min` after `math.`, giving
// `math.math.min`. Strip the module's own prefix and nothing else: a PATH import's
// members are already bare (`twice`, not `helper.twice`), and stripping a prefix
// that is not there is a no-op.
def module_label(nm: str, modname: str) -> str {
    if index_of(nm, "#") >= 0 {
        let key = method_key(nm);
        if parser.accessor_kind(nm) != "" || parser.operator_word(key) != "" { return "" }
        return key
    }
    let out = nm;
    let cut = modname + ".";
    if (modname != "" && len(nm) > len(cut) && nm[:len(cut)] == cut) { out = nm[len(cut):len(nm)]; };
    out
}

// The object's own name at a member position, or "" -- which is what makes
// `module_label` strip the right prefix.
def member_object_name(text: str, sps: [Span], off: long) -> str {
    let out = "";
    let h = object_hit(text, sps, off);
    if (is_some(h)) { let hit: Hit = h !; out = hit.name; };
    out
}

// A module member as a completion item: kind 3, Function, because every export of
// a linked unit is callable or a constant and the protocol has no better single
// answer. The label is the name, which is what the user types.
def module_item(name: str, detail: str, parameters: { str => [str] }) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(3);
    // An empty `detail` is OMITTED rather than sent blank, the same rule the
    // builtins follow: a member whose type the compiler did not give us carries no
    // type rather than an empty one.
    if (detail != "") { o["detail"] = json.str(detail); };
    // Keep `detail` the structural type. Named arguments belong to the
    // declaration and remain available even when no std source is installed.
    if (name in parameters) {
        o["documentation"] = json.str("Named arguments: " + join(parameters[name]!, ", "));
    };
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

// The 0-based character column at which the object of a member access begins, or
// -1 when the object is not something this can type.
//
// ONE identifier, and nothing else. `p.a` is answerable -- the object's type is
// the checker's, and a record's fields come out of it. `a.b.c` is not, because the
// object of the last dot is `a.b`, whose type the position table holds under
// `a`'s own start together with `a`'s; there is no position that means "the
// object of THIS dot", and answering with `a`'s type would be a wrong answer
// presented as a right one.
//
// So the rule is a text one and it refuses rather than approximates: the token
// before the dot must be an identifier, and the token before THAT must not be a
// `.` -- which is what makes it a chain rather than a bare name.
// The 0-based CHARACTER column at which the object of a member access begins, or
// -1 when there is none.
//
// `off` is the BYTE OFFSET of the member position (where the word being typed
// starts), which is what `nav.ident_at` takes and what the caller's `word_start`
// already is. An intermediate version of this took the LINE and a CHARACTER and
// converted them back to an offset -- and passed the byte offset through as the
// character, so on line 8 of a nine-line fixture it asked about byte 124 of line 8,
// which does not exist, found nothing, and answered -1. A record's fields then went
// nowhere and `p.a` offered the string methods that match the prefix. The rule is
// the same one as everywhere else here: bytes go to the scanner, characters come
// back out of it, and the two are converted exactly once, in `ident_at`.
// The identifier immediately before the member position at `off`, or none.
//
// This is the ONE place that steps back over the dot, and everything that needs
// "what is the object of this member access" comes through here -- the type
// lookup, the record fields, the module check. It is one place because a second
// one got it wrong: the type lookup and the module check each asked
// `ident_at(sps, text, off)` at the member position itself, which with nothing
// typed after the dot is the DOT, and a dot is not an identifier. So both
// silently found nothing and `z.` and `math.` fell through to the string methods.
def object_hit(text: str, sps: [Span], off: long) -> Hit? {
    let out: Hit? = none;
    if (off > 0) {
        // Step back over the dot itself and over any space before it, so `x . y`
        // works as well as `x.y` and a cursor sitting ON the dot works too.
        let k = off - 1;
        while (k > 0 && is_blank_at(text[k])) { k = k - 1; };
        out = nav.ident_at(sps, text, k);
    };
    out
}

def object_col(text: str, sps: [Span], off: long) -> long {
    let out = -1;
    let h = object_hit(text, sps, off);
    if (is_some(h)) {
        let hit: Hit = h !;
        out = hit.ch;
    };
    out
}

type ServeGenExport = { name: str, kind: long, detail: str };
type ServeImportCtx = { active: bool, selected_mod: str, from_path: str };

def serve_format_toks(toks: [Tok], lo: long, hi: long) -> str {
    let out = "";
    for k in lo..hi {
        let v = toks[k].v;
        let prev = k > lo ? toks[k - 1].v : "";
        let no_space = k == lo || v in [",", ")", "]", ">", ":", "?", ".", "("] || prev in ["(", "[", "<", "."];
        if !no_space { out += " " }
        out += v
    }
    out
}

def serve_generic_exports(modname: str) -> [ServeGenExport] {
    let out: [ServeGenExport] = [];
    if !(modname in std_generic_names()) { return out }
    let toks = std_generic_tokens(modname);
    let depth = 0;
    let i = 0;
    while i < len(toks) {
        let tk = toks[i];
        if tk.t == K.punct {
            if tk.v == "{" { depth++ }
            else if tk.v == "}" && depth > 0 { depth-- }
            i++;
            continue
        }
        if depth != 0 { i++; continue }
        if tk.t == K.id && tk.v == "type" && i + 1 < len(toks) && toks[i + 1].t == K.id {
            let nm = toks[i + 1].v;
            let j = i + 2;
            let targs = "";
            if j < len(toks) && toks[j].t == K.op && toks[j].v == "<" {
                let start = j;
                let ad = 1;
                j++;
                while j < len(toks) && ad > 0 {
                    if toks[j].t == K.op && toks[j].v == "<" { ad++ }
                    else if toks[j].t == K.op {
                        for c in 0..len(toks[j].v) { if toks[j].v[c] == '>' { ad-- } }
                    }
                    j++
                }
                targs = serve_format_toks(toks, start, j)
            }
            out += { name: nm, kind: 7, detail: "type " + nm + targs };
            i = j;
            continue
        }
        if tk.t == K.kw && tk.v == "def" && i + 1 < len(toks) && toks[i + 1].t == K.id && toks[i + 1].v != "new" {
            let nm = toks[i + 1].v;
            let j = i + 2;
            let sig_end = j;
            let pd = 0;
            while sig_end < len(toks) {
                let st = toks[sig_end];
                if st.t == K.punct && st.v == "(" { pd++ }
                else if st.t == K.punct && st.v == ")" && pd > 0 { pd-- }
                else if pd == 0 && st.t == K.punct && (st.v == "{" || st.v == ";") { break }
                sig_end++
            }
            out += { name: nm, kind: 3, detail: serve_format_toks(toks, j, sig_end) };
            i = sig_end;
            continue
        }
        i++
    }
    out
}

def serve_append_mod_extras(st: State, d: Doc, modname: str, prefix: str, seen: { str => bool }, items: [json.Val]) -> void {
    let us: [Unit] = [];
    if let some(pr) = xref_of(st, d) { us = pr.units }
    if !us.some(u => u.name == modname) && name_in_list(std_unit_names(), modname) {
        us = std_units([modname], st.pack, none)
    }
    let want = modname + ".";
    for u in us {
        if u.name != modname { continue }
        for entry in u.tys {
            if !entry.starts_with(want) { continue }
            let nl = index_of(entry, "\n");
            let nm = nl > len(want) ? entry[len(want):nl] : "";
            if nm == "" || nm.contains("$") || nm.contains("#") || (nm in seen) || !nm.starts_with(prefix) { continue }
            seen[nm] = true;
            items += serve_mod_type_item(nm, "type " + modname + "." + nm)
        }
    }
    for g in serve_generic_exports(modname) {
        if (g.name in seen) || !g.name.starts_with(prefix) { continue }
        seen[g.name] = true;
        if g.kind == 7 { items += serve_mod_type_item(g.name, g.detail) }
        else { items += module_item(g.name, g.detail, {}) }
    }
}

def module_member_sig(st: State, d: Doc, off: long, member_name: str) -> str {
    let sps = doc_spans(d);
    let obj_name = member_object_name(d.text, sps, off);
    let idx = doc_scope(d);
    if !(obj_name in idx.imports) { return "" }
    let modname = idx.imports[obj_name]!.name;
    for g in serve_generic_exports(modname) {
        if g.name == member_name {
            return g.kind == 7 ? g.detail : member_name + g.detail
        }
    }
    let params: { str => [str] } = {};
    let dummy: IdxDecl = { name: obj_name, kind: scope.D_IMPORT, file: d.path, line: 0, ch: 0, end_line: 0, end_ch: 0, detail: idx.imports[obj_name]!.path, doc: "", depth: 0, scope_start: -1, scope_end: -1, order: 0 };
    for s in module_exports(st, d, modname, dummy, params) {
        if module_label(s.name, modname) == member_name && s.typ.k != K.tunk {
            return member_name + tstr(s.typ)
        }
    }
    ""
}

def serve_import_context(text: str, sps: [Span], off: long) -> ServeImportCtx {
    let empty: ServeImportCtx = { active: false, selected_mod: "", from_path: "" };
    if off < 0 { return empty }
    let line = 1;
    for k in 0..off { if k < len(text) && byte_at(text, k) == 10 { line++ } }
    let imp_i = -1;
    for i in 0..len(sps) {
        if sps[i].line > line { break }
        if sps[i].line == line && sps[i].off < off && sps[i].kind == scan.K_contextual && text[sps[i].off:sps[i].end] == "import" {
            imp_i = i;
            break
        }
    }
    if imp_i < 0 { return empty }
    let in_brace = false;
    let saw_from = false;
    let j = imp_i + 1;
    while j < len(sps) && sps[j].line == line && sps[j].off < off {
        let w = text[sps[j].off:sps[j].end];
        if w == "{" { in_brace = true }
        else if w == "}" { in_brace = false }
        else if w == "from" { saw_from = true }
        j++
    }
    if in_brace {
        let k = j;
        while k < len(sps) && sps[k].line == line {
            if text[sps[k].off:sps[k].end] == "from" && k + 1 < len(sps) {
                let target = sps[k + 1];
                let raw = text[target.off:target.end];
                if target.kind == scan.K_string && len(raw) >= 2 {
                    return { active: true, selected_mod: basename_of(raw[1:len(raw) - 1]).replace(".y", ""), from_path: raw[1:len(raw) - 1] }
                }
                if target.kind == scan.K_ident {
                    if raw == "std" && k + 3 < len(sps) && text[sps[k + 2].off:sps[k + 2].end] == "." {
                        return { active: true, selected_mod: text[sps[k + 3].off:sps[k + 3].end], from_path: "" }
                    }
                    return { active: true, selected_mod: raw, from_path: "" }
                }
            }
            k++
        }
        return empty
    }
    if saw_from { return empty }
    { active: true, selected_mod: "", from_path: "" }
}

def serve_mod_name_item(name: str) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(9);
    o["detail"] = json.str("std." + name);
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

def serve_mod_type_item(name: str, detail: str) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(7);
    if detail != "" { o["detail"] = json.str(detail) }
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

def serve_type_item(name: str) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(7);
    o["detail"] = json.str("built-in type");
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

def serve_keyword_item(name: str) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(14);
    let doc = builtinhelp.keyword_doc(name);
    if doc != "" { o["documentation"] = json.str(doc) }
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

def is_blank_at(c: long) -> bool { c == 32 || c == 9 }

// The fields of a record type, as the checker's own Field records.
def record_fields(trec: Type) -> [Field] {
    let out: [Field] = [];
    if (trec.k == K.trec) {
        // The cast copies (TRec's layout is the union's shared `k` plus `fields`,
        // so nothing is lost) and is needed: `fields` is not a member of Type,
        // and reading it through the union is a type error rather than a
        // convenient default.
        let r = trec as TRec;
        out = r.fields;
    };
    out
}

def field_name(f: Field) -> str { f.name }
def field_type(f: Field) -> str { tstr(f.typ) }

// `sortText` on every completion item, which R6.3 requires and which was set by
// none of the five builders.
//
// It is the LABEL, and that is the whole of it rather than a stub. `sortText`
// exists to override the editor's sort key, and the only override this language
// would want is a rule that puts `_`-prefixed names first -- the convention in
// every language that has them, and the reason people reach for the field at all.
// No Y name can trigger it: no `src/y/std` unit declares a top-level name starting
// with `_`, and `y_` is the reserved prefix for generated labels, emitted under
// their bare name precisely so they never appear as declarations. So the rule would
// be untestable and the field would be decoration.
//
// Every builder below calls this rather than setting the key itself, so an item
// kind added later cannot forget. `t020_sorttext` asserts all five kinds carry it.
def sort_text(label: str) -> str { label }

// A record field as a completion item: kind 5, Field. `detail` is the field's type
// from the checker, so the list is readable without taking an item, and it is the
// same answer a hover on the field would give (see inferred_at).
def field_item(name: str, detail: str, kind: long = 5) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(kind);
    o["detail"] = json.str(detail);
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

// A case, or what an enum or its value offers.
def enum_item(m: EnumMember) -> json.Val {
    if m.method { return method_item(m.name, m.detail, m.doc) }
    let o = members_of(field_item(m.name, m.detail));
    if m.doc != "" { o["documentation"] = json.str(m.doc) }
    if m.doc.starts_with("A case") { o["kind"] = json.num(20) }
    json.object(o)
}

// A declared name as a completion item.
def completion_item(dcl: IdxDecl) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(dcl.name);
    o["sortText"] = json.str(sort_text(dcl.name));
    o["kind"] = json.num(completion_kind(dcl.kind));
    if (dcl.detail != "") { o["detail"] = json.str(dcl.detail); };
    if (dcl.doc != "") {
        let dm = json.obj();
        dm["kind"] = json.str("markdown");
        dm["value"] = json.str(dcl.doc);
        o["documentation"] = json.object(dm);
    };
    // The text to insert is the name alone: Y has no argument completion, so
    // inserting a signature would put a `(` in the buffer at a position the
    // user did not ask for one.
    let te = json.obj();
    te["newText"] = json.str(dcl.name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

// Method completion describes the explicit arguments, not the receiver.
def method_item(name: str, signature: str, doc: str = "") -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    o["kind"] = json.num(2);
    o["detail"] = json.str(signature);
    if doc != "" { o["documentation"] = json.str(doc) }
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

def builtin_item(name: str) -> json.Val {
    let o = json.obj();
    o["label"] = json.str(name);
    o["sortText"] = json.str(sort_text(name));
    let info = builtinhelp.builtin_help(name);
    o["kind"] = json.num(info.signature == "" ? 14 : 3);
    if info.signature != "" {
        o["detail"] = json.str(info.signature);
        o["labelDetails"] = json{"detail": info.signature[len(name):]}
    }
    if info.doc != "" { o["documentation"] = json.str(info.doc) }
    let te = json.obj();
    te["newText"] = json.str(name);
    o["textEdit"] = json.object(te);
    json.object(o)
}

// LSP CompletionItemKind for each kind of declaration index.y records. The
// numbers are the protocol's, and they are what an editor's icon list is
// indexed by: Function 3, Method 2, Variable 6, Constant 21, Class 7 (a `type`
// alias is a class-shaped thing), Module 9 (an `import`).
def completion_kind(kind: long) -> long {
    let k = 6;
    if (kind == scope.D_DEF || kind == scope.D_METHOD) { k = 3; }
    else if (kind == scope.D_PARAM) { k = 6; }
    else if (kind == scope.D_CONST) { k = 21; }
    else if (kind == scope.D_TYPE) { k = 7; }
    else if (kind == scope.D_IMPORT) { k = 9; }
    else if (kind == scope.D_SELF) { k = 6; };
    k
}

// A [long] as a JSON array of numbers. JSON has no integer type and `to long`
// covers every value a position or a length can take.
def numbers(xs: [long]) -> [json.Val] {
    let out: [json.Val] = [];
    foreach (x in xs) { out += json.num(x); }
    out
}

// One symbol, and its children, as the protocol's shape. `range` is what the
// outline uses to draw the extent; `selectionRange` is where "go to symbol" goes,
// which is the NAME -- sending the whole range there is the classic mistake, and
// it makes F2 land on the closing brace of a long function.
def symbols_json(xs: [SymEntry]) -> [json.Val] {
    let out: [json.Val] = [];
    foreach (x in xs) {
        let o = json.obj();
        o["name"] = json.str(x.name);
        if (x.detail != "") { o["detail"] = json.str(x.detail); }
        o["kind"] = json.num(x.kind);
        let rg = json.obj();
        let a = json.obj();
        a["line"] = json.num(x.line);
        a["character"] = json.num(x.ch);
        let b = json.obj();
        b["line"] = json.num(x.end_line);
        b["character"] = json.num(x.end_ch);
        rg["start"] = json.object(a);
        rg["end"] = json.object(b);
        o["range"] = json.object(rg);
        let sr = json.obj();
        let sa = json.obj();
        sa["line"] = json.num(x.sel_line);
        sa["character"] = json.num(x.sel_ch);
        let sb = json.obj();
        sb["line"] = json.num(x.sel_line);
        sb["character"] = json.num(x.sel_ch + len(x.name));
        sr["start"] = json.object(sa);
        sr["end"] = json.object(sb);
        o["selectionRange"] = json.object(sr);
        o["children"] = json.array(symbols_json(x.children));
        out += json.object(o);
    }
    out
}

// A whole-document edit's end: the last line, and the utf-16 units on it.
def end_position(text: str) -> json.Val {
    let lines = count_lines(text);
    let lbp = pos.line_bytes(text, lines);
    let e = json.obj();
    e["line"] = json.num(lines - 1);
    e["character"] = json.num(pos.u16_len(lbp, len(lbp)));
    json.object(e)
}

def count_lines(text: str) -> long {
    let n = 1;
    let i = 0;
    while (i < len(text)) {
        if (byte_at(text, i) == 10) { n = n + 1; }
        i = i + 1;
    }
    n
}

// ── small field readers ─────────────────────────────────────────────────
//
// Every accessor returns a zero value instead of none, because a malformed
// request must not crash the handler that reads it: a client that sends a field
// of the wrong type gets a wrong answer, which is recoverable, where an unwrap
// of none is a dead server.

def field_of(m: { str => json.Val }, k: str) -> json.Val {
    let v = m[k];
    let out = json.nul();
    if is_some(v) { out = v !; }
    out
}

// The members of a value that is an object, or an empty map.
def members_of(v: json.Val) -> { str => json.Val } {
    if let json.Object j = v { return j.members; };
    json.obj()
}

def str_field(v: json.Val, k: str) -> str {
    let s = "";
    let m = members_of(v);
    let f = m[k];
    if is_some(f) {
        let t = json.as_str(f !);
        if is_some(t) { s = t !; }
    };
    s
}

def long_field(v: json.Val, k: str) -> long {
    let n = 0;
    let m = members_of(v);
    let f = m[k];
    if is_some(f) {
        let t = json.as_long(f !);
        if is_some(t) { n = t !; }
    };
    n
}

// The parameter object of a request. A missing `params` is an empty object
// rather than an error: shutdown legitimately sends none.
def params_of(p: json.Val) -> { str => json.Val } {
    members_of(p)
}

def change_count(ch: json.Val) -> long {
    let n = 0;
    if let json.Arr a = ch {
        let items = a.items;
        n = len(items);
    };
    n
}

def change_at(ch: json.Val, i: long) -> json.Val {
    let out = json.nul();
    if let json.Arr a = ch {
        let items = a.items;
        if (i >= 0 && i < len(items)) { out = items[i]; }
    };
    out
}

export { Workspace, WorkspaceSymbol, WorkspaceFile, invalidate_source, changed_text, doc_spans, doc_scope, request_position, lsp_pos, resolve_name, after_dot, member_object_name, type_of_object, module_member_sig, xref_of, Doc, State, server_state, NO_VERSION, E_PARSE, E_INVALID_REQUEST, E_METHOD_NOT_FOUND,
    E_INVALID_PARAMS, E_INTERNAL, E_NOT_INITIALIZED, E_REQUEST_CANCELLED, result_msg, error_msg,
    notify_msg, doc_get, doc_has, doc_put, doc_drop, uri_path, doc_dir, diag_json, publish_params,
    publish_for, path_uri, refresh, sort_text, note_open, note_change, note_close, on_did_open,
    on_did_change, on_did_save, on_did_close, on_exit, do_initialize, read_check_on_change, read_timing,
    do_shutdown, do_formatting, do_document_symbols, numbers, symbols_json, end_position, count_lines,
    field_of, members_of, str_field, long_field, params_of, change_count, change_at, inferred_at,
    type_at, none_type, before_dot_col, object_col, record_fields, field_item, field_name, field_type,
    do_completion, do_definition, do_hover };
