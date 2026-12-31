// Rich source diagnostics: compact/context/rich frames, syntax colour,
// grouping nearby findings, clickable locations and NO_COLOR handling.
// The driver supplies installed preferences; non-TTY keeps the legacy
// one-line shape unless the command line explicitly forced a format.
import env;
import fs;
import tui;

export { DiagNote, diag_render_configure, diag_render_set_mode, diag_render_set_color,
    diag_render_enabled, diag_render_notes, diag_render_compact_line, dr_color_on, dr_links_on, DR_EDITOR,
    dr_link, dr_abs_path, dr_uri_path };

type DiagNote = { code: str, severity: str, msg: str, file: str, line: long, col: long,
    location: str, help: str };

let DR_FORMAT = "compact";
let DR_CFG_FORMAT = "compact";
let DR_COLOR = "auto";
let DR_LINKS = "auto";
let DR_HIGHLIGHT = true;
let DR_GROUP = true;
let DR_EDITOR = "auto";
let DR_FORCED = false;
let DR_FORMAT_EXPLICIT = false;
let DR_COLOR_EXPLICIT = false;

const DR_RESET = "\x1b[0m";
const DR_DIM = "\x1b[2m";
const DR_RED = "\x1b[1;31m";
const DR_YELLOW = "\x1b[1;33m";
const DR_BLUE = "\x1b[1;34m";
const DR_CYAN = "\x1b[36m";
const DR_GREEN = "\x1b[32m";
const DR_MAGENTA = "\x1b[35m";
const DR_LOC = "\x1b[1;36m";

let DR_TYPES = ["str", "long", "float", "bool", "byte", "void", "f32", "Result", "bigint", "u32", "u64"];
let DR_KEYWORDS = ["let", "const", "def", "ndef", "if", "else", "while", "for", "foreach",
    "in", "return", "break", "continue", "defer", "try", "match", "type", "distinct", "enum",
    "readonly", "as", "to", "is", "new", "catch", "fail", "import", "export", "cabi",
    "embed", "from", "region", "heap", "mutex", "sem", "spawn", "fork", "lock", "join",
    "some", "none", "true", "false", "self"];

def diag_render_configure(prefs: { str => str }) -> void {
    let f = prefs["diagnostics.format"] ?? "";
    if (f in ["compact", "context", "rich"]) {
        DR_CFG_FORMAT = f;
        if (!DR_FORMAT_EXPLICIT) { DR_FORMAT = f; };
    };
    let c = prefs["diagnostics.color"] ?? "";
    if ((c in ["auto", "always", "never"]) && !DR_COLOR_EXPLICIT) { DR_COLOR = c; };
    let l = prefs["diagnostics.links"] ?? "";
    if (l in ["auto", "always", "never"]) { DR_LINKS = l; };
    let h = prefs["diagnostics.highlight"] ?? "";
    if (h == "true" || h == "false") { DR_HIGHLIGHT = h == "true"; };
    let g = prefs["diagnostics.group"] ?? "";
    if (g == "true" || g == "false") { DR_GROUP = g == "true"; };
    let e = prefs["diagnostics.editor"] ?? "";
    if (e == "auto" || e == "vscode") { DR_EDITOR = e; };
};

def diag_render_set_mode(mode: str) -> void {
    if (mode == "auto") {
        DR_FORMAT_EXPLICIT = false;
        DR_FORMAT = DR_CFG_FORMAT;
        DR_FORCED = false;
    } else if (mode == "short") {
        DR_FORMAT_EXPLICIT = true;
        DR_FORMAT = "short";
        DR_FORCED = true;
    } else if (mode in ["compact", "context", "rich"]) {
        DR_FORMAT_EXPLICIT = true;
        DR_FORMAT = mode;
        DR_FORCED = true;
    };
};

def diag_render_set_color(mode: str) -> void {
    if (mode in ["auto", "always", "never"]) {
        DR_COLOR_EXPLICIT = true;
        DR_COLOR = mode;
    };
};

def dr_stderr_tty() -> bool {
    tui.is_tty(2)
};

def dr_no_color() -> bool {
    let v = env.get("NO_COLOR") ?? "";
    len(v) > 0
};

def diag_render_enabled() -> bool {
    DR_FORCED || dr_stderr_tty()
};

def dr_color_on() -> bool {
    if (dr_no_color()) { return false; };
    if (DR_COLOR == "never") { return false; };
    if (DR_COLOR == "always") { return true; };
    dr_stderr_tty()
};

def dr_links_on() -> bool {
    if (dr_no_color()) { return false; };
    if (DR_LINKS == "never") { return false; };
    if (DR_LINKS == "always") { return true; };
    dr_stderr_tty()
};

def dr_sgr(code: str, text: str, on: bool) -> str {
    if (on) { code + text + DR_RESET } else { text }
};

def dr_sev_color(severity: str) -> str {
    if (severity == "error") { DR_RED }
    else if (severity == "warning") { DR_YELLOW }
    else { DR_BLUE }
};

def dr_is_ident_start(c: long) -> bool {
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
};

def dr_is_ident_cont(c: long) -> bool {
    dr_is_ident_start(c) || (c >= '0' && c <= '9')
};

def dr_strip_cr(s: str) -> str {
    if (len(s) > 0 && s[len(s) - 1] == '\r') { s[:len(s) - 1] } else { s }
};

def dr_read_lines(file: str) -> [str] {
    if (len(file) == 0) { return []; };
    let out: [str] = [];
    match(fs.read_text(file)) {
        { value: text } => { out = split(text, "\n"); },
        { error: _ } => { out = []; }
    };
    out
};

def dr_digits(n: long) -> long {
    let d = 1;
    let v = n;
    while (v >= 10) { v = v / 10; d++; };
    d
};

def dr_pad_left(s: str, w: long) -> str {
    if (len(s) >= w) { s } else { " ".repeat(w - len(s)) + s }
};

def dr_location(n: DiagNote) -> str {
    if (len(n.location) > 0) { return n.location; };
    if (len(n.file) > 0) {
        if (n.line > 0) { return n.file + ":" + n.line as str };
        return n.file;
    };
    if (n.line > 0) { return n.line as str };
    ""
};

// Legacy compact line, byte-identical to the old direct print path.
def diag_render_compact_line(n: DiagNote) -> str {
    dr_location(n) + ":" + n.col as str + ": " + n.severity + ": " + n.msg + "\n"
};

def dr_abs_path(p: str) -> str {
    if (len(p) == 0) { return ""; };
    if (p[:1] == "/" || p[1:2] == ":") { return p; };
    match(env.cwd()) {
        { value: cwd } => { cwd + "/" + p },
        { error: _ } => { p }
    }
};

let DR_HEX = "0123456789ABCDEF";
def dr_hex2(c: long) -> str {
    let hi = (c >> 4) & 15;
    let lo = c & 15;
    DR_HEX[hi:hi + 1] + DR_HEX[lo:lo + 1]
};

def dr_uri_path(p: str) -> str {
    let out = "";
    for i in 0..len(p) {
        let c = p[i];
        let keep = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9') || c == '/' || c == '-' || c == '_'
        || c == '.' || c == '~' || c == ':';
        if (keep) { out += chr(c); } else { out += "%" + dr_hex2(c); };
    };
    out
};

def dr_link_uri(n: DiagNote) -> str {
    let abs = dr_abs_path(n.file);
    if (len(abs) == 0) { return ""; };
    let p = dr_uri_path(abs);
    if (DR_EDITOR == "vscode") {
        let lead = if (p[:1] == "/") { "" } else { "/" };
        return "vscode://file" + lead + p + ":" + n.line as str + ":" + n.col as str;
    };
    "file://" + (if (p[:1] == "/") { "" } else { "/" }) + p + "#L" + n.line as str
};

def dr_link(text: str, uri: str, on: bool) -> str {
    if (on && len(uri) > 0) {
        "\x1b]8;;" + uri + "\x1b\\" + text + "\x1b]8;;\x1b\\"
    } else { text }
};

def dr_header_loc(n: DiagNote) -> str {
    if (len(n.file) > 0 && n.line > 0) { return n.file + ":" + n.line as str; };
    let at = dr_location(n);
    if (len(at) > 0) { return at; };
    if (len(n.file) > 0) { return n.file; };
    n.line as str
};

def dr_header(n: DiagNote, color: bool, links: bool) -> str {
    let label = if (len(n.code) > 0) { n.severity + "[" + n.code + "]" } else { n.severity };
    let sev = dr_sgr(dr_sev_color(n.severity), label, color);
    let left = dr_expand_tabs(dr_header_loc(n)) + ":" + n.col as str;
    let loc = dr_sgr(DR_LOC, left, color);
    if (links) { loc = dr_link(loc, dr_link_uri(n), true); };
    sev + " " + loc + "\n"
};

def dr_expand_tabs(s: str) -> str {
    let out = "";
    let col = 0;
    for i in 0..len(s) {
        let c = s[i];
        if (c == '\t') {
            let n = 4 - (col % 4);
            out += " ".repeat(n);
            col += n;
        } else {
            out += if c < 32 || c == 127 { "?" } else { chr(c) };
            col += 1;
        };
    };
    out
};

def dr_visual_col(raw: str, col: long) -> long {
    let stop = col - 1;
    if (stop < 0) { stop = 0; };
    if (stop > len(raw)) { stop = len(raw); };
    let vis = 0;
    for i in 0..stop {
        let c = raw[i];
        if (c == '\t') { vis += 4 - (vis % 4); }
        else if ((c & 192) != 128) { vis += 1; };
    };
    vis
};

def dr_is_op(c: long) -> bool {
    c == '+' || c == '-' || c == '*' || c == '/' || c == '%' || c == '&' || c == '|'
    || c == '^' || c == '<' || c == '>' || c == '=' || c == '!' || c == ':'
    || c == '?' || c == '.'
};

// The byte range of the token starting at 1-based byte column `col`, or
// [start, start+1] when there is no clearer token.
def dr_token_span(raw: str, col: long) -> [long] {
    let n = len(raw);
    let start = col - 1;
    if (start < 0) { start = 0; };
    if (start >= n) { return [start, start + 1]; };
    let c = raw[start];
    let stop = start + 1;
    if (dr_is_ident_start(c)) {
        while (stop < n && dr_is_ident_cont(raw[stop])) { stop += 1; };
    } else if (c >= '0' && c <= '9') {
        while (stop < n) {
            let d = raw[stop];
            if (!(dr_is_ident_cont(d) || d == '.')) { break; };
            if (d == '.' && stop + 1 < n && raw[stop + 1] == '.') { break; };
            stop += 1;
        };
    } else if (c == '"' || c == '\'') {
        let q = c;
        let triple = start + 2 < n && raw[start + 1] == q && raw[start + 2] == q;
        stop = if (triple) { start + 3 } else { start + 1 };
        let closed = false;
        while (!closed && stop < n) {
            if (raw[stop] == '\\' && stop + 1 < n) {
                stop += 2;
            } else if (triple && stop + 2 < n && raw[stop] == q && raw[stop + 1] == q && raw[stop + 2] == q) {
                stop += 3;
                closed = true;
            } else if (!triple && raw[stop] == q) {
                stop += 1;
                closed = true;
            } else { stop += 1; };
        };
    } else if (dr_is_op(c)) {
        while (stop < n && dr_is_op(raw[stop])) { stop += 1; };
    };
    if (stop > n) { stop = n; };
    if (stop <= start) { stop = start + 1; };
    [start, stop]
};

def dr_span_width(raw: str, span: [long]) -> long {
    let w = 0;
    let lo = span[0];
    let hi = span[1];
    if (lo < 0) { lo = 0; };
    if (hi > len(raw)) { hi = len(raw); };
    for i in lo..hi {
        let c = raw[i];
        if (c == '\t') { w += 4 - (w % 4); }
        else if ((c & 192) != 128) { w += 1; };
    };
    if (w < 1) { w = 1; };
    // Very long literals should not draw a line across the terminal.
    if (w > 80) { w = 80; };
    w
};

def dr_is_kw(word: str) -> bool {
    word in DR_KEYWORDS
};

type DRHL = { text: str, block: bool };

def dr_highlight(s: str, block: bool, on: bool) -> DRHL {
    let out = "";
    let i = 0;
    let n = len(s);
    let inb = block;
    while (i < n) {
        let c = s[i];
        if (inb) {
            let close = index_of(s[i:], "*/");
            let stop = if (close < 0) { n } else { i + close + 2 };
            let seg = s[i:stop];
            out += dr_sgr(DR_DIM, seg, on);
            i = stop;
            if (close >= 0) { inb = false; };
        } else if (c == '/' && i + 1 < n && s[i + 1] == '/') {
            out += dr_sgr(DR_DIM, s[i:], on);
            i = n;
        } else if (c == '/' && i + 1 < n && s[i + 1] == '*') {
            let close = index_of(s[i + 2:], "*/");
            let stop = if (close < 0) { n } else { i + 2 + close + 2 };
            out += dr_sgr(DR_DIM, s[i:stop], on);
            i = stop;
            if (close < 0) { inb = true; };
        } else if (c == '"' || c == '\'') {
            let q = c;
            let triple = i + 2 < n && s[i + 1] == q && s[i + 2] == q;
            let j = if (triple) { i + 3 } else { i + 1 };
            let closed = false;
            while (!closed && j < n) {
                if (s[j] == '\\' && j + 1 < n) {
                    j += 2;
                } else if (triple && j + 2 < n && s[j] == q && s[j + 1] == q && s[j + 2] == q) {
                    j += 3;
                    closed = true;
                } else if (!triple && s[j] == q) {
                    j += 1;
                    closed = true;
                } else { j += 1; };
            };
            let stop = if (j > n) { n } else { j };
            out += dr_sgr(DR_GREEN, s[i:stop], on);
            i = stop;
        } else if (c >= '0' && c <= '9') {
            let j = i + 1;
            while (j < n) {
                let d = s[j];
                if (dr_is_ident_cont(d) || d == '.') {
                    if (d == '.' && j + 1 < n && s[j + 1] == '.') { break; };
                    j += 1;
                } else { break; };
            };
            out += dr_sgr(DR_YELLOW, s[i:j], on);
            i = j;
        } else if (dr_is_ident_start(c)) {
            let j = i + 1;
            while (j < n && dr_is_ident_cont(s[j])) { j += 1; };
            let word = s[i:j];
            if (dr_is_kw(word)) {
                out += dr_sgr(DR_MAGENTA, word, on);
            } else if (word in DR_TYPES) {
                out += dr_sgr(DR_CYAN, word, on);
            } else {
                out += word;
            };
            i = j;
        } else {
            out += chr(c);
            i += 1;
        };
    };
    { text: out, block: inb }
};

// Block-comment state before each source line, computed once per file in a
// batch (not once per diagnostic group).
def dr_block_states(lines: [str]) -> [bool] {
    let out: [bool] = [];
    let block = false;
    foreach (ln in lines) {
        out += block;
        block = (dr_highlight(dr_strip_cr(ln), block, false)).block;
    };
    out
};

def dr_code_help(code: str) -> str {
    if (code == "Y100") { return "check the syntax near this point; a delimiter or keyword may be missing"; }
    if (code == "Y101") { return "check the name, type or expression at this position"; }
    if (code == "Y102") { return "keep the value within its region or allocate it in a longer-lived region"; }
    if (code == "Y103") { return "check lifetime, ownership or promise requirements here"; }
    if (code == "Y104") { return "rename one duplicate definition; imported files share one namespace"; }
    if (code == "Y105") { return "check the active build restrictions, target and cabi rules"; }
    if (code == "Y106") { return "check the file path, module name and import"; }
    if (code == "Y107") { return "check the compile-time generator or meta block"; }
    if (code == "Y108") { return "simplify the nesting or data shape here"; }
    if (code == "Y200") { return "this warning describes legal code; adjust the code or ignore it"; }
    ""
};

def dr_note_help(n: DiagNote) -> str {
    if (len(n.help) > 0) { return n.help; };
    let m = n.msg;
    if (m.contains("undefined variable") || m.contains("undefined name") || m.contains("unknown name")) {
        return "declare the name before this use, check its spelling, or import the module that defines it";
    };
    if (m.contains("unused import")) { return "remove the import or use a name from it"; }
    if (m.contains("unused variable")) { return "remove the binding or use it"; }
    if (m.contains("duplicate definition")) { return "rename one of the definitions, or remove the duplicate"; }
    if (m.contains("cannot find module")) { return "check the import path and the file name"; }
    if (m.contains("is not used") || m.contains("value computed here")) { return "use the result or discard the expression"; }
    if (m.contains("expected") && m.contains("got")) { return "make the expression match the expected type, or convert it explicitly"; }
    if (m.contains("does not fit")) { return "use a wider type or an explicit checked conversion"; }
    dr_code_help(n.code)
};

type DRGroup = { file: str, notes: [DiagNote], lo: long, hi: long };

def dr_build_groups(notes: [DiagNote]) -> [DRGroup] {
    let out: [DRGroup] = [];
    let i = 0;
    while (i < len(notes)) {
        let n = notes[i];
        let g: DRGroup = { file: n.file, notes: [n], lo: n.line, hi: n.line };
        let j = i + 1;
        let go = DR_GROUP && n.line > 0;
        while (go && j < len(notes)) {
            let m = notes[j];
            if (m.file != g.file || m.line <= 0) { break; };
            let dist = if (m.line < g.lo) { g.lo - m.line }
            else if (m.line > g.hi) { m.line - g.hi } else { 0 };
            if (dist > 2 || len(g.notes) >= 12) { break; };
            let nlo = if (m.line < g.lo) { m.line } else { g.lo };
            let nhi = if (m.line > g.hi) { m.line } else { g.hi };
            if (nhi - nlo > 4) { break; };
            g.notes += m;
            if (m.line < g.lo) { g.lo = m.line; };
            if (m.line > g.hi) { g.hi = m.line; };
            j += 1;
        };
        out += g;
        i = j;
    };
    out
};

def dr_render_group(g: DRGroup, lines: [str], blocks: [bool], color: bool, links: bool) -> str {
    let out = "";
    foreach (n in g.notes) { out += dr_header(n, color, links); };
    let count = len(lines);
    let seen_help: [str] = [];
    let missing = count == 0 || g.lo < 1 || g.lo > count;
    if (missing) {
        foreach (n in g.notes) {
            out += dr_sgr(DR_DIM, "  = ", color) + dr_expand_tabs(n.msg) + "\n";
            if (DR_FORMAT == "rich") {
                let h = dr_note_help(n);
                if (len(h) > 0 && !(h in seen_help)) {
                    seen_help += h;
                    out += dr_sgr(DR_DIM, "  = help: " + h, color) + "\n";
                };
            };
        };
        return out;
    };
    let start = g.lo;
    let end = g.hi;
    if (DR_FORMAT != "compact") {
        start -= 1;
        end += 1;
    };
    if (start < 1) { start = 1; };
    if (end > count) { end = count; };
    let w = dr_digits(end);
    let bar = " │ ";
    let blank = dr_sgr(DR_DIM, " " + " ".repeat(w) + bar, color);
    let highlight = color && DR_HIGHLIGHT && len(blocks) >= end;
    let l = start;
    while (l <= end) {
        let raw = dr_strip_cr(lines[l - 1]);
        let expanded = dr_expand_tabs(raw);
        let shown = expanded;
        if (highlight) {
            let hl = dr_highlight(expanded, blocks[l - 1], true);
            shown = hl.text;
        };
        let num = dr_sgr(DR_DIM, " " + dr_pad_left(l as str, w) + bar, color);
        out += num + shown + "\n";
        foreach (n in g.notes) {
            if (n.line == l) {
                let vis = dr_visual_col(raw, n.col);
                let span = dr_token_span(raw, n.col);
                let width = dr_span_width(raw, span);
                out += blank + " ".repeat(vis)
                + dr_sgr(dr_sev_color(n.severity), "^".repeat(width), color)
                + " " + dr_expand_tabs(n.msg) + "\n";
                if (DR_FORMAT == "rich") {
                    let h = dr_note_help(n);
                    if (len(h) > 0 && !(h in seen_help)) {
                        seen_help += h;
                        out += dr_sgr(DR_DIM, " " + " ".repeat(w + 2) + "= help: " + h, color) + "\n";
                    };
                };
            };
        };
        l += 1;
    };
    foreach (n in g.notes) {
        if (n.line < start || n.line > end) {
            out += dr_sgr(DR_DIM, "  = ", color) + dr_expand_tabs(n.msg) + "\n";
            if (DR_FORMAT == "rich") {
                let h = dr_note_help(n);
                if (len(h) > 0 && !(h in seen_help)) {
                    seen_help += h;
                    out += dr_sgr(DR_DIM, " " + " ".repeat(w + 2) + "= help: " + h, color) + "\n";
                };
            };
        };
    };
    out
};

def diag_render_notes(notes: [DiagNote]) -> void {
    if (len(notes) == 0) { return; };
    if (!diag_render_enabled() || DR_FORMAT == "short") {
        foreach (n in notes) { eprint(diag_render_compact_line(n)); };
        return;
    };
    let color = dr_color_on();
    let links = dr_links_on();
    let groups = dr_build_groups(notes);
    let last_file = "";
    let lines: [str] = [];
    let blocks: [bool] = [];
    let want_blocks = color && DR_HIGHLIGHT;
    foreach (g in groups) {
        if (g.file != last_file) {
            lines = dr_read_lines(g.file);
            last_file = g.file;
            blocks = if (want_blocks) { dr_block_states(lines) } else { [] };
        };
        eprint(dr_render_group(g, lines, blocks, color, links));
    };
};
