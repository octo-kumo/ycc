// Discover before resolving imports. Keep source positions intact even when a
// filtered subtree contains imports, generic templates or meta generators.
import lexer from "./lexer.y";
import source_diag from "./source_diag.y";

type Scope = { id: str, parent: str, line: long, col: long, group: bool, selected: bool }
type TestRange = { start: long, end: long, parent: long }
type TestPlan = { scopes: [Scope], ranges: [TestRange] }

let scan_error = "";
let scan_error_msg = "";
let scan_error_line = 0;
let scan_error_col = 0;
def invalid_test(file: str, t: Tok, message: str, discovery: bool) -> TestPlan {
    scan_error = file + ":" + t.line as str + ":" + t.col as str + ": error: " + message;
    scan_error_msg = message;
    scan_error_line = t.line;
    scan_error_col = t.col;
    if !discovery { source_diag.diagnostic_fatal("Y100", message, scan_error, file, t.line, t.col) }
    { scopes: [], ranges: [] }
}

// Reject obvious non-declarations before building a second token stream.
// Comments can separate any two tokens, so defer to the lexer at a slash.
def may_have_tests(src: str) -> bool {
    let first = index_of(src, "test");
    if first < 0 { return false }
    let boundaries = ['\n', '\r', ';', '{', '}', '/'];
    for i in first..len(src) - 4 {
        if src[i] != 't' || src[i+1] != 'e' || src[i+2] != 's' || src[i+3] != 't' { continue }
        // Mirror test_plan's statement boundary. A preceding block comment
        // may hide a newline, so leave that case to the lexer.
        let before = i;
        while before > 0 && (src[before-1] == ' ' || src[before-1] == '\t') { before-- }
        if before > 0 && !(src[before-1] in boundaries) { continue }
        let j = i + 4;
        if lexer.is_ident_continue(src[j]) { continue }
        while j < len(src) && lexer.is_blank_byte(src[j]) { j++ }
        while j < len(src) && lexer.is_ident_continue(src[j]) { j++ }
        while j < len(src) && lexer.is_blank_byte(src[j]) { j++ }
        if j < len(src) && (src[j] == '{' || src[j] == '/') { return true }
    }
    false
}

def test_plan(src: str, file: str, implicit: bool, filter: str, discovery: bool) -> TestPlan {
    let root: Scope = { id: file, parent: "", line: 1, col: 1, group: false, selected: filter == "" || file.contains(filter) };
    let plan: TestPlan = { scopes: [root], ranges: [{ start: 0, end: len(src), parent: -1 }] };
    if !may_have_tests(src) {
        if !implicit { plan.scopes = [] }
        return plan
    }
    // The editor scanner keeps f-strings whole and tolerates malformed tokens
    // in excluded scopes. Comments cannot introduce a test or close its body.
    let ts = lexer.tokenize_lsp(src).filter(t => t.t != K.comment && t.t != K.doc);
    let depth = 0;
    let parent = 0;
    let names: {str => bool} = {};
    let opens = ["{", "(", "["];
    let closes = ["}", ")", "]"];
    let separators = [";", "{", "}"];
    let i = 0;
    while i < len(ts) - 1 {
        let t = ts[i];
        if t.t == K.punct {
            if t.v in opens { depth++ }
            if t.v in closes {
                if depth == 0 && parent != 0 && t.v == "}" {
                    plan.ranges[parent].end = t.end;
                    parent = plan.ranges[parent].parent
                } else { depth-- }
            }
        }
        if t.t == K.id && t.v == "test" && (i == 0 || t.newline || (ts[i-1].t == K.punct && ts[i-1].v in separators)) {
            let open = i + 1;
            let name = t.line as str + ":" + t.col as str;
            if ts[open].t == K.id { name = ts[open].v; open++ }
            if open < len(ts) && ts[open].t == K.punct && ts[open].v == "{" {
                if depth != 0 { return invalid_test(file, t, "test scopes belong directly in a module or test scope", discovery) }
                let outer = plan.scopes[parent];
                outer.group = true;
                let id = outer.id + " › " + name;
                if id in names { return invalid_test(file, t, "duplicate test scope '" + name + "'", discovery) }
                names[id] = true;
                plan.scopes += { id, parent: outer.id, line: t.line, col: t.col, group: false, selected: outer.selected || id.contains(filter) };
                plan.ranges += { start: t.off, end: -1, parent };
                parent = len(plan.scopes) - 1;
                i = open
            }
        }
        i++
    }
    if parent != 0 { return invalid_test(file, ts[len(ts)-1], "unclosed test scope", discovery) }
    i = len(plan.scopes) - 1;
    while i > 0 {
        if plan.scopes[i].selected { plan.scopes[plan.ranges[i].parent].selected = true }
        i--
    }
    if !implicit && !root.group { plan.scopes = [] }
    plan
}

def test_scan(src: str, file: str, implicit: bool, filter: str) -> [Scope] {
    scan_error = "";
    scan_error_msg = "";
    scan_error_line = 0;
    scan_error_col = 0;
    if !implicit && !src.contains("test") { return [] }
    test_plan(src, file, implicit, filter, true).scopes
}

// The driver sets these only in a fresh, uncached worker compilation.
let worker_events = "";
let worker_file = "";
let worker_filter = "";
let worker_implicit = false;
let worker_ids: [str] = [];
// When true (LSP analysis of the active buffer), keep test scopes in the
// entry file so type checking, diagnostics, hover and completion cover them.
let editor_check_tests = false;

def set_editor_check(on: bool) -> void { editor_check_tests = on }

def configure_worker(file: str, events: str, filter: str, implicit: bool) -> void {
    worker_file = file;
    worker_events = events;
    worker_filter = filter;
    worker_implicit = implicit
}

def select_tests(src: str, file: str, entry: bool, program: bool) -> str {
    if entry && editor_check_tests { return src }
    let worker = program && worker_events != "";
    let active = entry && worker;
    if active { file = worker_file; worker_ids = [] }
    let parts: [str] = [];
    let at = 0;
    if src.contains("test") {
        let plan = test_plan(src, file, active && worker_implicit, worker_filter, false);
        for i in 1..len(plan.scopes) {
            let r = plan.ranges[i];
            if r.start < at { continue }
            if active && plan.scopes[i].selected { worker_ids += plan.scopes[i].id; continue }
            parts += src[at:r.start];
            let blank = bytes(src[r.start:r.end]);
            for j in 0..len(blank) {
                if blank[j] != '\n' { blank[j] = ' ' }
            }
            parts += from_bytes(blank)
            at = r.end
        }
    }
    if at != 0 { parts += src[at:]; src = join(parts, "") }
    src
}

export { Scope, test_scan, scan_error, scan_error_msg, scan_error_line, scan_error_col, select_tests,
    configure_worker, set_editor_check, editor_check_tests, worker_events, worker_file, worker_implicit, worker_ids }
