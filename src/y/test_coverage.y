// test_coverage.y — opt-in project coverage inventory, worker instrumentation
// and report aggregation for `ycc test --coverage`.
//
// An inventory is built once by the test runner from project sources (before
// dead-code removal and including modules no test imports), written as a TSV
// file and passed to every worker compilation as --test-coverage=<path>.
// Workers only read the inventory and emit C<TAB>site events through
// std.test.worker_hit(site). Hits from every worker are merged by stable site
// id, so generic specializations map back to their original source sites.
import lexer from "./lexer.y";
import imscope from "./import_scope.y";
import fs;
import env;
import node_schema from "./ast_nodes.y";
import type_nodes from "./type_nodes.y";

type CovSite = { id: str, file: str, kind: str, line: long, col: long, end_line: long, end_col: long };
type CovFile = { file: str, covered: long, total: long, missing: [str], incomplete: bool };
type CovReport = { files: [CovFile], covered: long, total: long,
    lines_covered: long, lines_total: long,
    funcs_covered: long, funcs_total: long,
    branches_covered: long, branches_total: long, complete: bool };
type CovLoc = { file: str, line: long };
type CovArmRes = { node: Node, next: long };

const COV_HEADER = "ycc-coverage 1";
const COV_ARM_NONPUNCT = [",", "{", "}", "(", ")", "[", "]"];
const COV_ARM_CLOSERS = [")", "]", "}"];
const COV_LINE_SKIP_PUNCT = [")", "]", "}", ",", ";", ":", "{"];
const COV_LINE_SKIP_KW = ["else", "ndef"];
const COV_LINE_SKIP_ID = ["catch", "test", "import", "export", "type", "enum", "typedef", "distinct", "cabi", "embed", "from"];
const COV_LINE_SKIP_PREV_PUNCT = ["(", "[", ",", ":", "="];
const COV_LINE_SKIP_PREV_KW = ["let", "const", "in", "return", "defer", "try"];

// ── paths and small helpers ───────────────────────────────────────────────

def cov_cwd() -> str {
    let r = env.cwd();
    match r { { value: v } => v, { error: _ } => "." }
};

def cov_norm(p: str) -> str {
    let parts = split(p.replace("\\", "/"), "/");
    let out: [str] = [];
    let abs = p[:1] == "/";
    for i in 0..len(parts) {
        let seg = parts[i];
        if seg == "" || seg == "." {
        } else if seg == ".." {
            if len(out) > 0 && out[len(out) - 1] != ".." { out = out[:len(out) - 1] } else if !abs { out += seg };
        } else { out += seg };
    };
    let r = join(out, "/");
    if abs { "/" + r } else if r == "" { "." } else { r }
};

def cov_abs(p: str) -> str {
    if p == "" { return ""; };
    if p[:1] == "/" { return cov_norm(p); };
    cov_norm(cov_cwd() + "/" + p)
};

def cov_display(file: str) -> str {
    let cwd = cov_abs(".");
    let f = cov_abs(file);
    if f == cwd { return "."; };
    if f.starts_with(cwd + "/") { return f[len(cwd) + 1:]; };
    f
};

def cov_read(path: str) -> str {
    let r = fs.read_text(path);
    match r { { value: v } => v, { error: _ } => "" }
};

def cov_write(path: str, text: str) -> bool {
    let r = fs.write_text(path, text);
    match r { { value: _ } => true, { error: _ } => false }
};

def cov_site(file: str, kind: str, line: long, col: long, end_line: long, end_col: long) -> CovSite {
    { id: file + ":" + line as str + ":" + col as str + ":" + kind, file, kind, line, col, end_line, end_col }
};

def cov_tok_end(tok: Tok, starts: [long], src: str) -> TokenPosition {
    if tok.off >= 0 && tok.end > tok.off && tok.end <= len(src) {
        let off = tok.end - 1;
        let idx = tok.line - 1;
        while idx + 1 < len(starts) && starts[idx + 1] <= off { idx++; };
        { line: idx + 1, col: off - starts[idx] + 1 }
    } else {
        let extra = if len(tok.v) > 0 { len(tok.v) - 1 } else { 0 };
        { line: tok.line, col: tok.col + extra }
    }
};

def cov_line_starts(src: str) -> [long] {
    let starts: [long] = [0];
    for i in 0..len(src) {
        if src[i] == '\n' { starts += i + 1; };
    };
    starts
};

// ── source token masking ─────────────────────────────────────────────────

def cov_is_punct(t: Tok, v: str) -> bool { t.t == K.punct && t.v == v };
def cov_is_op(t: Tok, v: str) -> bool { t.t == K.op && t.v == v };
def cov_is_kw(t: Tok, v: str) -> bool { t.t == K.kw && t.v == v };
def cov_is_id(t: Tok, v: str) -> bool { t.t == K.id && t.v == v };

// Matching `}` for the `{` at token open, or -1.
def cov_match_brace(toks: [Tok], open: long) -> long {
    let depth = 0;
    let j = open;
    while j < len(toks) {
        let t = toks[j];
        if t.t == K.punct && t.v == "{" { depth++; }
        else if t.t == K.punct && t.v == "}" {
            depth--;
            if depth == 0 { return j; }
        };
        j++;
    };
    -1
};

// Tokens inside meta blocks, test scopes and non-executable declarations are
// skipped from the source inventory.
def cov_mask(src: str, toks: [Tok]) -> [bool] {
    let n = len(toks);
    let skip: [bool] = [];
    for k0 in 0..n { skip += false; };
    let i = 0;
    // Meta blocks #{ ... }# (including nested blocks).
    while i < n {
        let t = toks[i];
        if t.t == K.op && t.v == "#" && i + 1 < n && cov_is_punct(toks[i + 1], "{") {
            skip[i] = true; skip[i + 1] = true;
            let depth = 1;
            let j = i + 2;
            while j < n && depth > 0 {
                skip[j] = true;
                let u = toks[j];
                if u.t == K.op && u.v == "#" && j + 1 < n && cov_is_punct(toks[j + 1], "{") {
                    skip[j + 1] = true; depth++; j += 2;
                } else if u.t == K.punct && u.v == "}" && j + 1 < n && cov_is_op(toks[j + 1], "#") {
                    skip[j + 1] = true; depth--; j += 2;
                } else { j++; };
            };
            i = j;
        } else { i++; };
    };
    // Inline test scopes.
    i = 0;
    let prev = -1;
    while i < n {
        if skip[i] { i++; continue; };
        let t = toks[i];
        let boundary = i == 0 || (prev >= 0 && toks[prev].line < t.line) ||
            (prev >= 0 && toks[prev].t == K.punct && (toks[prev].v == ";" || toks[prev].v == "{" || toks[prev].v == "}"));
        if boundary && t.t == K.id && t.v == "test" {
            let open = -1;
            if i + 1 < n && cov_is_punct(toks[i + 1], "{") { open = i + 1; }
            else if i + 2 < n && toks[i + 1].t == K.id && cov_is_punct(toks[i + 2], "{") { open = i + 2; };
            if open >= 0 {
                let close = cov_match_brace(toks, open);
                if close >= 0 {
                    for k in i..close + 1 { skip[k] = true; };
                    i = close + 1;
                    prev = close;
                    continue;
                };
            };
        };
        prev = i;
        i++;
    };
    // Non-executable top-level declarations: imports, exports, types.
    i = 0;
    prev = -1;
    while i < n {
        if skip[i] { i++; continue; };
        let t = toks[i];
        let boundary = i == 0 || (prev >= 0 && toks[prev].line < t.line) ||
            (prev >= 0 && toks[prev].t == K.punct && (toks[prev].v == ";" || toks[prev].v == "{" || toks[prev].v == "}"));
        let word = t.v;
        let decl = boundary && (t.t == K.id || t.t == K.kw) &&
            (word in ["import", "export", "type", "enum", "typedef", "distinct", "cabi", "embed"]);
        if decl {
            let depth = 0;
            let j = i;
            let done = false;
            while j < n && !done {
                let u = toks[j];
                if j > i && depth == 0 && u.line > toks[j - 1].line {
                    done = true;
                    break;
                };
                skip[j] = true;
                if u.t == K.punct && (u.v == "{" || u.v == "(" || u.v == "[") { depth++; }
                else if u.t == K.punct && (u.v == "}" || u.v == ")" || u.v == "]") { depth--; };
                if depth == 0 && u.t == K.punct && u.v == ";" { done = true; };
                j++;
            };
            i = j;
            prev = i - 1;
            continue;
        };
        prev = i;
        i++;
    };
    skip
};

// ── source scanner ───────────────────────────────────────────────────────

def cov_prev_idx(skip: [bool], n: long) -> [long] {
    let out: [long] = [];
    for k0 in 0..n { out += -1; };
    let last = -1;
    for i in 0..n {
        out[i] = last;
        if !skip[i] { last = i; };
    };
    out
};

def cov_next_idx(skip: [bool], n: long) -> [long] {
    let out: [long] = [];
    for k0 in 0..n { out += -1; };
    let last = -1;
    let i = n - 1;
    while i >= 0 {
        out[i] = last;
        if !skip[i] { last = i; };
        i--;
    };
    out
};

def cov_brace_is_block(toks: [Tok], skip: [bool], prev: long) -> bool {
    if prev < 0 { return true; };
    let p = toks[prev];
    if p.t == K.op { return p.v == ">" || p.v == "?" || p.v == "=>"; };
    if p.t == K.punct {
        if p.v == ")" { return true; };
        return false;
    };
    if p.t == K.kw {
        return p.v == "else" || p.v == "try" || p.v == "defer";
    };
    if p.t == K.id {
        return !(p.v in ["return", "in", "as", "to", "is", "none"]);
    };
    // Conditions and range loops often end with a literal.
    p.t == K.num || p.t == K.str || p.t == K.bool
};

def cov_ternary_at(toks: [Tok], skip: [bool], i: long, prev: [long], nxt: [long]) -> bool {
    let p = prev[i];
    let j = nxt[i];
    if p < 0 || j < 0 { return false; };
    let pt = toks[p];
    let nt = toks[j];
    // T? in a type is followed by a type terminator or punctuation.
    if pt.t == K.punct && pt.v in ["(", "[", ",", ":", ";", "=", "{"] { return false; };
    if nt.t == K.punct && nt.v in ["=", ",", ")", "]", "}", ";", ":", "(", "[", "{"] { return false; };
    if nt.t == K.op && nt.v in ["=", "|", "&", ".", "??", "->", "=>", "?", "::"] { return false; };
    true
};

def cov_is_match_at(toks: [Tok], skip: [bool], i: long) -> long {
    // The opening `{` of a match, or -1 when `match` is just an identifier.
    let j = i + 1;
    let n = len(toks);
    let pd = 0;
    let bd = 0;
    while j < n {
        let t = toks[j];
        if skip[j] { j++; continue; };
        if t.t == K.punct {
            if t.v == "(" { pd++; }
            else if t.v == ")" { if pd > 0 { pd--; } else { return -1; } }
            else if t.v == "[" { bd++; }
            else if t.v == "]" { if bd > 0 { bd--; } else { return -1; } }
            else if t.v == "{" && pd == 0 && bd == 0 { return j; }
            else if t.v == ";" && pd == 0 && bd == 0 { return -1; }
            else if t.v == "}" && pd == 0 && bd == 0 { return -1; }
        } else if pd == 0 && bd == 0 && t.newline && j > i + 1 {
            // a match subject can span lines after an operator, but a new
            // statement before `{` means this was an ordinary name
            let k = j - 1;
            while k > i && skip[k] { k--; };
            if k > i && toks[k].t != K.op && !(t.t == K.punct && t.v == ".") { return -1; };
        };
        j++;
    };
    -1
};

// Arm count and spans of a match body starting at `{` (open).
def cov_match_arms(toks: [Tok], skip: [bool], open: long, close: long) -> [long] {
    // Returns [start0, end0, start1, end1, ...] token indices.
    let out: [long] = [];
    let j = open + 1;
    while j < close {
        while j < close && skip[j] { j++; };
        if j >= close { break; };
        if toks[j].t == K.punct && toks[j].v == "," { j++; continue; };
        let start = j;
        // Walk the pattern and guard to `=>` at this arm's depth.
        let pd = 0; let bd = 0; let cd = 0;
        let arrow = -1;
        while j < close && arrow < 0 {
            let t = toks[j];
            if !skip[j] {
                if t.t == K.punct {
                    if t.v == "(" { pd++; } else if t.v == ")" { pd--; }
                    else if t.v == "[" { bd++; } else if t.v == "]" { bd--; }
                    else if t.v == "{" { cd++; } else if t.v == "}" { cd--; };
                };
                if pd == 0 && bd == 0 && cd == 0 && t.t == K.op && t.v == "=>" { arrow = j; break; };
            };
            j++;
        };
        if arrow < 0 { break; };
        j = arrow + 1;
        // Walk the arm body to the next comma at depth zero or the closing brace.
        pd = 0; bd = 0; cd = 0;
        let end = arrow;
        while j < close {
            let t = toks[j];
            if !skip[j] {
                if t.t == K.punct {
                    if t.v == "(" { pd++; } else if t.v == ")" { if pd > 0 { pd--; }; }
                    else if t.v == "[" { bd++; } else if t.v == "]" { if bd > 0 { bd--; }; }
                    else if t.v == "{" { cd++; } else if t.v == "}" { if cd > 0 { cd--; }; }
                    else if t.v == "," && pd == 0 && bd == 0 && cd == 0 { break; };
                };
                if t.t != K.punct || !(t.v in COV_ARM_NONPUNCT) { end = j; }
                else if t.v in COV_ARM_CLOSERS { end = j; };
            };
            j++;
        };
        if end < start { end = start; };
        out += start;
        out += end;
        if j < close && toks[j].t == K.punct && toks[j].v == "," { j++; };
    };
    out
};

def cov_scan_source(file: str, src: str) -> [CovSite] {
    let f = cov_abs(file);
    let toks = lexer.tokenize(src);
    let n = len(toks);
    let skip = cov_mask(src, toks);
    let prev = cov_prev_idx(skip, n);
    let nxt = cov_next_idx(skip, n);
    let starts = cov_line_starts(src);
    let sites: [CovSite] = [];
    let seen_lines: {long => bool} = {};
    let brace_kinds: [long] = [];
    let paren = 0;
    let bracket = 0;
    let lit_braces = 0;
    let prev_sig = -1;
    let i = 0;
    while i < n {
        if skip[i] { i++; continue; };
        let t = toks[i];
        if t.t == K.eof { break; };
        // Update contexts on opening/closing punctuation before scanning.
        if t.t == K.punct && t.v == "{" {
            let isblk = cov_brace_is_block(toks, skip, prev_sig);
            let kind = if isblk { 0 } else { 1 };
            brace_kinds += kind;
            if kind == 1 { lit_braces++; };
            prev_sig = i;
            i++;
            continue;
        } else if t.t == K.punct && t.v == "}" {
            if len(brace_kinds) > 0 {
                let kind = brace_kinds[len(brace_kinds) - 1];
                brace_kinds = brace_kinds[:len(brace_kinds) - 1];
                if kind == 1 { lit_braces--; };
            };
            prev_sig = i;
            i++;
            continue;
        } else if t.t == K.punct && t.v == "(" { paren++; prev_sig = i; i++; continue; }
        else if t.t == K.punct && t.v == ")" { if paren > 0 { paren--; }; prev_sig = i; i++; continue; }
        else if t.t == K.punct && t.v == "[" { bracket++; prev_sig = i; i++; continue; }
        else if t.t == K.punct && t.v == "]" { if bracket > 0 { bracket--; }; prev_sig = i; i++; continue; };

        // Executable statement line site.
        let first_on_line = prev_sig < 0 || toks[prev_sig].line < t.line;
        if first_on_line && paren == 0 && bracket == 0 && lit_braces == 0 {
            let ok = true;
            if t.t == K.punct && (t.v in COV_LINE_SKIP_PUNCT) { ok = false; };
            if t.t == K.kw && (t.v in COV_LINE_SKIP_KW) { ok = false; };
            if t.t == K.id && (t.v in COV_LINE_SKIP_ID) { ok = false; };
            if ok && prev_sig >= 0 {
                let p = toks[prev_sig];
                if p.t == K.op && p.v != "!" { ok = false; }
                else if p.t == K.punct && (p.v in COV_LINE_SKIP_PREV_PUNCT) { ok = false; }
                else if p.t == K.kw && (p.v in COV_LINE_SKIP_PREV_KW) { ok = false; };
            };
            if ok && !(t.line in seen_lines) {
                seen_lines[t.line] = true;
                let e = cov_tok_end(t, starts, src);
                sites += cov_site(f, "line", t.line, t.col, e.line, e.col);
            };
        };

        // Function entry.
        if t.t == K.kw && t.v == "def" {
            let end_pos = cov_tok_end(t, starts, src);
            // span through the body's closing brace when present
            let j = i + 1;
            let pd = 0;
            while j < n {
                let u = toks[j];
                if !skip[j] {
                    if u.t == K.punct && u.v == "(" { pd++; }
                    else if u.t == K.punct && u.v == ")" { if pd > 0 { pd--; }; }
                    else if u.t == K.punct && u.v == "{" && pd == 0 {
                        let c = cov_match_brace(toks, j);
                        if c >= 0 { end_pos = cov_tok_end(toks[c], starts, src); };
                        break;
                    } else if u.newline && j > i + 1 && pd == 0 { break; };
                };
                j++;
            };
            sites += cov_site(f, "func", t.line, t.col, end_pos.line, end_pos.col);
        };

        // if / assert conditions (both outcomes).
        if t.t == K.kw && t.v == "if" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "if_true", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "if_false", t.line, t.col, e.line, e.col);
        } else if t.t == K.id && t.v == "assert" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "assert_true", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "assert_false", t.line, t.col, e.line, e.col);
        } else if t.t == K.kw && t.v == "while" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "while_body", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "while_exit", t.line, t.col, e.line, e.col);
        } else if t.t == K.kw && t.v == "for" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "for_body", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "for_exit", t.line, t.col, e.line, e.col);
        } else if t.t == K.kw && t.v == "foreach" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "foreach_body", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "foreach_exit", t.line, t.col, e.line, e.col);
        } else if t.t == K.kw && t.v == "try" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "try_ok", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "try_err", t.line, t.col, e.line, e.col);
        } else if t.t == K.id && t.v == "match" {
            let open = cov_is_match_at(toks, skip, i);
            if open >= 0 {
                let close = cov_match_brace(toks, open);
                if close >= 0 {
                    let arms = cov_match_arms(toks, skip, open, close);
                    let ai = 0;
                    let k = 0;
                    while k + 1 < len(arms) {
                        let e = cov_tok_end(toks[arms[k + 1]], starts, src);
                        sites += cov_site(f, "match_arm_" + ai as str, t.line, t.col, e.line, e.col);
                        ai++;
                        k += 2;
                    };
                };
            };
        };

        // Operators with lazy right-hand paths.
        if t.t == K.op && t.v == "&&" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "and_short", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "and_rhs", t.line, t.col, e.line, e.col);
        } else if t.t == K.op && t.v == "||" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "or_short", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "or_rhs", t.line, t.col, e.line, e.col);
        } else if t.t == K.op && t.v == "??" {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "fallback_some", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "fallback_none", t.line, t.col, e.line, e.col);
        } else if t.t == K.op && t.v == "?" && cov_ternary_at(toks, skip, i, prev, nxt) {
            let e = cov_tok_end(t, starts, src);
            sites += cov_site(f, "ternary_true", t.line, t.col, e.line, e.col);
            sites += cov_site(f, "ternary_false", t.line, t.col, e.line, e.col);
        };

        prev_sig = i;
        i++;
    };
    sites
};

// ── inventory files ──────────────────────────────────────────────────────

def cov_esc(s: str) -> str {
    let out = "";
    for i in 0..len(s) {
        let c = s[i];
        if c == '\\' { out += "\\\\"; }
        else if c == '\t' { out += "\\t"; }
        else if c == '\n' { out += "\\n"; }
        else if c == '\r' { out += "\\r"; }
        else { out += s[i:i + 1]; };
    };
    out
};

def cov_unesc(s: str) -> str {
    let out = "";
    let i = 0;
    while i < len(s) {
        let c = s[i];
        if c == '\\' && i + 1 < len(s) {
            let d = s[i + 1];
            if d == 't' { out += "\t"; }
            else if d == 'n' { out += "\n"; }
            else if d == 'r' { out += "\r"; }
            else if d == '\\' { out += "\\"; }
            else { out += s[i:i + 2]; };
            i += 2;
        } else { out += s[i:i + 1]; i++; };
    };
    out
};

def cov_encode_inventory(sites: [CovSite]) -> str {
    let out = [COV_HEADER + "\n"];
    for s in sites {
        out += "s\t" + cov_esc(s.id) + "\t" + cov_esc(s.file) + "\t" + cov_esc(s.kind) + "\t"
            + s.line as str + "\t" + s.col as str + "\t" + s.end_line as str + "\t" + s.end_col as str + "\n";
    };
    join(out, "")
};

def cov_to_long(s: str) -> long {
    let v = s to long;
    if v == none { return 0; };
    v!
};

def cov_decode_inventory(text: str) -> [CovSite] {
    let sites: [CovSite] = [];
    let lines = split(text, "\n");
    for i in 0..len(lines) {
        let line = lines[i];
        if line == "" || line == COV_HEADER { continue; };
        let p = split(line, "\t");
        if len(p) >= 8 && p[0] == "s" {
            sites += { id: cov_unesc(p[1]), file: cov_unesc(p[2]), kind: cov_unesc(p[3]),
                line: cov_to_long(p[4]), col: cov_to_long(p[5]),
                end_line: cov_to_long(p[6]), end_col: cov_to_long(p[7]) };
        };
    };
    sites
};

def write_inventory(path: str, sites: [CovSite]) -> bool {
    cov_write(path, cov_encode_inventory(sites))
};

def read_inventory(path: str) -> [CovSite] {
    cov_decode_inventory(cov_read(path))
};

// ── project discovery ────────────────────────────────────────────────────

def cov_add_unique(xs: [str], p: str) -> void {
    if p == "" { return; };
    let q = cov_abs(p);
    for x in xs {
        if x == q { return; };
    };
    xs += q;
};

def cov_skip_path(p: str) -> bool {
    let q = "/" + cov_abs(p) + "/";
    if q.contains("/test/") || q.contains("/std/") || q.contains("/build/") ||
        q.contains("/node_modules/") || q.contains("/.git/") || q.contains("/generated/") {
        return true;
    };
    q.contains("/test/support/") || q.contains("/test/fixtures/")
};

def cov_walk_y(dir: str, out: [str]) -> void {
    if fs.exists(dir + "/.ycc-test-ignore") { return; };
    let names: [str] = [];
    let r = fs.list_dir(dir);
    match r { { value: v } => { names = v; }, { error: _ } => { return; } };
    for name in names {
        let p = dir + "/" + name;
        if fs.is_dir(p, false) {
            if !name.starts_with(".") && !(name in ["test", "std", "build", "vendor", "dist", "_check", "node_modules", "generated"]) {
                cov_walk_y(p, out);
            };
        } else if name.ends_with(".y") {
            if !cov_skip_path(p) { cov_add_unique(out, p); };
        };
    };
};

def cov_quoted_items(text: str) -> [str] {
    let out: [str] = [];
    let i = 0;
    while i < len(text) {
        if text[i] == '"' {
            let j = i + 1;
            let buf = "";
            while j < len(text) && text[j] != '"' {
                if text[j] == '\\' && j + 1 < len(text) {
                    let d = text[j + 1];
                    if d == 'n' { buf += "\n"; }
                    else if d == 't' { buf += "\t"; }
                    else { buf += text[j + 1:j + 2]; };
                    j += 2;
                } else { buf += text[j:j + 1]; j++; };
            };
            out += buf;
            i = j + 1;
        } else { i++; };
    };
    out
};

// Source roots and entry files from a small y.toml reader (no dependency on
// the package loader, so this module stays usable from the bootstrapped driver).
def cov_manifest_paths(root: str) -> { dirs: [str], files: [str] } {
    let dirs: [str] = [];
    let files: [str] = [];
    let text = cov_read(root + "/y.toml");
    if text == "" { return { dirs, files }; };
    let lines = split(text, "\n");
    let tab = "";
    let i = 0;
    while i < len(lines) {
        let line = trim(lines[i]);
        while line.ends_with(";") { line = line[:len(line) - 1]; };
        if line.starts_with("[") && line.ends_with("]") {
            tab = trim(line[1:len(line) - 1]);
            if tab.starts_with("[") && tab.ends_with("]") { tab = trim(tab[1:len(tab) - 1]); };
            i++;
            continue;
        };
        let eq = index_of(line, "=");
        if eq > 0 && tab != "" {
            let key = trim(line[:eq]);
            let val = trim(line[eq + 1:]);
            if tab == "package" && key == "src" {
                let all = val;
                while !all.contains("]") && i + 1 < len(lines) {
                    i++;
                    all += " " + trim(lines[i]);
                };
                for item in cov_quoted_items(all) { dirs += root + "/" + item; };
            } else if tab == "package" && key == "lib" {
                let xs = cov_quoted_items(val);
                if len(xs) > 0 { files += root + "/" + xs[0]; };
            } else if tab == "bin" {
                let xs = cov_quoted_items(val);
                if len(xs) > 0 { files += root + "/" + xs[0]; };
            };
        };
        i++;
    };
    { dirs, files }
};

def inventory(root: str, extra: [str]) -> [CovSite] {
    let r = if root == "" { cov_abs(".") } else { cov_abs(root) };
    let files: [str] = [];
    if fs.is_file(r) {
        if r.ends_with(".y") && !cov_skip_path(r) { cov_add_unique(files, r); };
    } else if fs.is_dir(r, false) {
        let mf = cov_manifest_paths(r);
        for d in mf.dirs {
            if fs.is_dir(d, false) { cov_walk_y(cov_abs(d), files); };
        };
        for f in mf.files {
            if fs.is_file(f) && f.ends_with(".y") && !cov_skip_path(f) { cov_add_unique(files, f); };
        };
        if len(files) == 0 {
            let src = r + "/src";
            if fs.is_dir(src, false) { cov_walk_y(src, files); }
            else { cov_walk_y(r, files); };
        };
    };
    for e in extra {
        if e != "" {
            let a = cov_abs(e);
            if fs.is_file(a) && a.ends_with(".y") && !cov_skip_path(a) { cov_add_unique(files, a); }
            else if (fs.is_dir(a, false)) { cov_walk_y(a, files); };
        };
    };
    let sites: [CovSite] = [];
    let seen: {str => bool} = {};
    for file in files {
        let src = cov_read(file);
        if src == "" { continue; };
        for s in cov_scan_source(file, src) {
            if !(s.id in seen) {
                seen[s.id] = true;
                sites += s;
            };
        };
    };
    sites
};

def prepare(inventory_path: str, root: str, extras: [str]) -> bool {
    let sites = inventory(root, extras);
    write_inventory(inventory_path, sites)
};

// ── worker instrumentation ───────────────────────────────────────────────

let cov_worker = false;
let cov_exact: {str => str} = {};
let cov_by_line: {str => str} = {};
let cov_locs: {long => CovLoc} = {};

def cov_key(file: str, line: long, col: long, kind: str) -> str {
    file + ":" + line as str + ":" + col as str + ":" + kind
};

def cov_clear_maps() -> void {
    cov_exact = {};
    cov_by_line = {};
    cov_locs = {};
};

def coverage_configure_worker(path: str) -> void {
    cov_clear_maps();
    cov_worker = false;
    if path == "" { return; };
    let sites = read_inventory(path);
    for s in sites {
        let f = cov_abs(s.file);
        cov_exact[cov_key(f, s.line, s.col, s.kind)] = s.id;
        if s.kind == "line" { cov_by_line[f + ":" + s.line as str] = s.id; };
    };
    cov_worker = len(sites) > 0;
};

def cov_lookup(file: str, line: long, col: long, kind: str) -> str {
    let k = cov_key(cov_abs(file), line, col, kind);
    let v = cov_exact[k];
    if v == none { return ""; };
    v!
};

def cov_loc(line: long) -> CovLoc {
    if line <= 0 { return { file: "", line: 0 }; };
    let hit = cov_locs[line];
    if hit != none { return hit!; };
    let loc = imscope.import_location(line);
    let sep = last_index_of(loc, ":");
    let res: CovLoc = { file: "", line: 0 };
    if sep > 0 {
        let path = loc[:sep];
        if path != "" && !path.starts_with("line ") {
            res = { file: cov_abs(path), line: cov_to_long(loc[sep + 1:]) };
        };
    };
    cov_locs[line] = res;
    res
};

def cov_site_at(loc: CovLoc, res_line: long, col: long, kind: str) -> str {
    if !cov_worker || loc.file == "" || loc.line == 0 { return ""; };
    cov_lookup(loc.file, loc.line, col, kind)
};

def cov_site_any(loc: CovLoc, line: long, col: long, kinds: [str]) -> str {
    let found = "";
    for k in kinds {
        if found == "" {
            let s = cov_site_at(loc, line, col, k);
            if s != "" { found = s; };
        };
    };
    found
};

def cov_line_site(loc: CovLoc, line: long) -> str {
    if !cov_worker || loc.file == "" || loc.line == 0 { return ""; };
    let v = cov_by_line[loc.file + ":" + loc.line as str];
    if v == none { return ""; };
    v!
};

def cov_hit(site: str, ln: long, cl: long) -> Node {
    let arg: Node = { eid: 0, k: K.str, v: site, line: ln, col: cl };
    let obj: Node = { eid: 0, k: K.id, v: "YTestRuntime", line: ln, col: cl };
    let callee: Node = { eid: 0, k: K.dot, obj: obj, key: "worker_hit", nline: ln, ncol: cl, line: ln, col: cl };
    let args: [Node] = [arg];
    let call: Call = { eid: 0, k: K.call, callee: callee, args: args, names: [], order: [], line: ln, col: cl };
    call
};

def cov_prepend(body: Node, site: str, ln: long, cl: long) -> Node {
    if site == "" { return body; };
    let hit = cov_hit(site, ln, cl);
    if body.k == K.block {
        let b = body as Block;
        let st: [Node] = [hit];
        st += b.stmts;
        let nb: Block = { ...b, stmts: st };
        nb
    } else {
        let st: [Node] = [hit, body];
        let nb: Block = { eid: 0, k: K.block, stmts: st, line: ln, col: cl };
        nb
    }
};

def cov_prepend_stmt(nodes: [Node], site: str, ln: long, cl: long, before: bool) -> [Node] {
    if site == "" { return nodes; };
    if before {
        let out: [Node] = [cov_hit(site, ln, cl)];
        out += nodes;
        out
    } else {
        let out = nodes;
        out += cov_hit(site, ln, cl);
        out
    }
};

def cov_is_worker_scope(n: Node) -> bool {
    if n.k != K.call { return false; };
    let c = n as Call;
    if c.callee.k != K.dot { return false; };
    let d = c.callee as Dot;
    if d.key != "worker_scope" { return false; };
    if d.obj.k != K.id { return false; };
    (d.obj as Leaf).v == "YTestRuntime"
};

def cov_is_name_start(n: Node, prefix: str) -> bool {
    if n.k != K.decl { return false; };
    let d = n as Decl;
    d.name.starts_with(prefix)
};

def cov_is_match_block(b: Block, loc: CovLoc) -> bool {
    if len(b.stmts) < 2 { return false; };
    if !cov_is_name_start(b.stmts[0], "$m") { return false; };
    let s = b.stmts[1];
    if s.k != K.kw_if && s.k != K.block { return false; };
    cov_site_at(loc, b.line, b.col, "match_arm_0") != ""
};

def cov_is_fallback_block(b: Block, loc: CovLoc) -> bool {
    if len(b.stmts) < 2 { return false; };
    if !cov_is_name_start(b.stmts[0], "$fallback") { return false; };
    b.stmts[1].k == K.kw_if && cov_site_at(loc, b.line, b.col, "fallback_some") != ""
};

// Instrument a match's generated if chain. `idx` is the next arm index.
def cov_instrument_arms(node: Node, loc: CovLoc, res_line: long, idx: long) -> CovArmRes {
    if node.k == K.kw_if && node.line == res_line {
        let f = node as If;
        let cond = cov_instrument_node(f.cond);
        let site = cov_site_at(loc, res_line, f.col, "match_arm_" + idx as str);
        let then = cov_instrument_node(f.then);
        let then2 = cov_prepend(then, site, f.line, f.col);
        let next = if site != "" { idx + 1 } else { idx };
        let els = f.els;
        let els2 = cov_instrument_node(els);
        if els.k == K.kw_if && els.line == res_line && cov_is_arm_chain(els) {
            let r = cov_instrument_arms(els, loc, res_line, next);
            els2 = r.node;
            let nf: If = { ...f, cond: cond, then: then2, els: els2 };
            return { node: nf, next: r.next };
        };
        // Wildcard/fallback arm, if the source scanner counted one.
        let fs = cov_site_at(loc, res_line, els.col, "match_arm_" + next as str);
        if fs != "" {
            els2 = cov_prepend(els2, fs, els.line, els.col);
            next++;
        };
        let nf: If = { ...f, cond: cond, then: then2, els: els2 };
        { node: nf, next }
    } else {
        let a: Node = node;
        let an: Node = a;
        // final fallback block for an explicit wildcard pattern body
        let fs = cov_site_at(loc, res_line, node.col, "match_arm_" + idx as str);
        if fs != "" {
            let body = cov_instrument_node(node);
            let wrapped = cov_prepend(body, fs, node.line, node.col);
            return { node: wrapped, next: idx + 1 };
        };
        { node: an, next: idx }
    }
};

def cov_is_arm_chain(n: Node) -> bool {
    // A generated arm check is an if with a condition and a body.
    if n.k != K.kw_if { return false; };
    let f = n as If;
    f.has_else
};

def cov_instrument_match(b: Block, loc: CovLoc) -> Block {
    let out: [Node] = [];
    let i = 0;
    while i < len(b.stmts) {
        let s = b.stmts[i];
        if i == 0 || !cov_is_name_start(s, "$m") {
            if s.k == K.kw_if {
                let r = cov_instrument_arms(s, loc, b.line, 0);
                out += r.node;
            } else {
                out += cov_instrument_node(s);
            };
        } else {
            out += cov_instrument_node(s);
        };
        i++;
    };
    let nb: Block = { ...b, stmts: out };
    nb
};

def cov_instrument_fallback(b: Block, loc: CovLoc) -> Block {
    let out: [Node] = [];
    let i = 0;
    while i < len(b.stmts) {
        let s = b.stmts[i];
        if s.k == K.kw_if {
            let f = s as If;
            let cond = cov_instrument_node(f.cond);
            let st = cov_site_at(loc, b.line, f.col, "fallback_some");
            let sn = cov_site_at(loc, b.line, f.col, "fallback_none");
            let then = cov_prepend(cov_instrument_node(f.then), st, f.line, f.col);
            let els = cov_prepend(cov_instrument_node(f.els), sn, f.line, f.col);
            let nf: If = { ...f, cond: cond, then: then, els: els };
            out += nf;
        } else {
            out += cov_instrument_node(s);
        };
        i++;
    };
    let nb: Block = { ...b, stmts: out };
    nb
};

def cov_instrument_if(f: If) -> If {
    let loc = cov_loc(f.line);
    let cond = cov_instrument_node(f.cond);
    let st = cov_site_any(loc, f.line, f.col, ["if_true", "ternary_true", "assert_true"]);
    let sf = cov_site_any(loc, f.line, f.col, ["if_false", "ternary_false", "assert_false"]);
    let then = cov_prepend(cov_instrument_node(f.then), st, f.line, f.col);
    let els = f.els;
    let has_else = f.has_else;
    let els2: Node = els;
    if has_else || sf != "" {
        els2 = cov_prepend(cov_instrument_node(els), sf, f.line, f.col);
        if !has_else && sf != "" { has_else = true; };
    };
    { ...f, cond: cond, then: then, els: els2, has_else: has_else }
};

def cov_instrument_loop_body(body: Node, site: str, ln: long, cl: long) -> Node {
    cov_prepend(cov_instrument_node(body), site, ln, cl)
};

def cov_instrument_bin(b: Bin) -> Node {
    // Short-circuit branches are instrumented at the native emitter, where
    // both outcomes and flow narrowing remain intact.
    let nl = cov_instrument_node(b.l);
    let nr = cov_instrument_node(b.r);
    let nb: Bin = { ...b, l: nl, r: nr };
    nb
};

def cov_loop_exit_site(node: Node) -> str {
    let loc = cov_loc(node.line);
    let found = "";
    if node.k == K.kw_while { found = cov_site_at(loc, node.line, node.col, "while_exit"); }
    else if node.k == K.kw_for { found = cov_site_any(loc, node.line, node.col, ["for_exit", "foreach_exit"]); }
    else if node.k == K.kw_foreach || node.k == K.forrange {
        found = cov_site_any(loc, node.line, node.col, ["foreach_exit", "for_exit"]);
    };
    found
};

def cov_instrument_loop(node: Node) -> Node {
    let loc = cov_loc(node.line);
    if node.k == K.kw_while {
        let w = node as While;
        let site = cov_site_at(loc, w.line, w.col, "while_body");
        let cond = cov_instrument_node(w.cond);
        let body = cov_instrument_loop_body(w.body, site, w.line, w.col);
        let nw: While = { ...w, cond: cond, body: body };
        return nw;
    } else if node.k == K.kw_for {
        let f = node as For;
        let site = cov_site_any(loc, f.line, f.col, ["for_body", "foreach_body"]);
        let init = cov_instrument_node(f.init);
        let cond = cov_instrument_node(f.cond);
        let step = cov_instrument_node(f.step);
        let body = cov_instrument_loop_body(f.body, site, f.line, f.col);
        let nf: For = { ...f, init: init, cond: cond, step: step, body: body };
        return nf;
    } else if node.k == K.kw_foreach {
        let f = node as Foreach;
        let site = cov_site_any(loc, f.line, f.col, ["foreach_body", "for_body"]);
        let iter = cov_instrument_node(f.iter);
        let body = cov_instrument_loop_body(f.body, site, f.line, f.col);
        let nf: Foreach = { ...f, iter: iter, body: body };
        return nf;
    } else if node.k == K.forrange {
        let f = node as ForRange;
        let site = cov_site_any(loc, f.line, f.col, ["for_body", "foreach_body"]);
        let lo = cov_instrument_node(f.lo);
        let hi = cov_instrument_node(f.hi);
        let body = cov_instrument_loop_body(f.body, site, f.line, f.col);
        let nf: ForRange = { ...f, lo: lo, hi: hi, body: body };
        return nf;
    };
    node
};

def cov_stmt_line_skip(s: Node) -> bool {
    if s.k == K.typedef || s.k == K.err || s.k == K.void || s.k == K.decl && (s as Decl).kind in ["def", "native", "type"] {
        return true;
    };
    false
};

def cov_instrument_stmts(stmts: [Node], loc: CovLoc, match_mode: bool) -> [Node] {
    let out: [Node] = [];
    let i = 0;
    while i < len(stmts) {
        let s = stmts[i];
        let sloc = cov_loc(s.line);
        let line_site = if cov_stmt_line_skip(s) { "" } else { cov_line_site(sloc, s.line) };
        let is_loop = s.k == K.kw_while || s.k == K.kw_for || s.k == K.kw_foreach || s.k == K.forrange;
        let exit_site = if is_loop { cov_loop_exit_site(s) } else { "" };
        let ns = cov_instrument_node(s);
        if line_site != "" { out += cov_hit(line_site, s.line, s.col); };
        out += ns;
        if exit_site != "" { out += cov_hit(exit_site, s.line, s.col); };
        i++;
    };
    out
};

def cov_instrument_block(b: Block) -> Block {
    let loc = cov_loc(b.line);
    if cov_is_match_block(b, loc) { return cov_instrument_match(b, loc); };
    if cov_is_fallback_block(b, loc) { return cov_instrument_fallback(b, loc); };
    let stmts = cov_instrument_stmts(b.stmts, loc, false);
    let nb: Block = { ...b, stmts: stmts };
    nb
};

def cov_instrument_node(node: Node) -> Node {
    if !cov_worker { return node; };
    let k = node.k;
    if k == K.err || k == K.eof { return node; };
    if k == K.call && cov_is_worker_scope(node) { return node; };
    if k == K.block { return cov_instrument_block(node as Block); };
    if k == K.func {
        let f = node as Func;
        let floc = cov_loc(f.line);
        let site = cov_site_at(floc, f.line, f.col, "func");
        let lsite = cov_line_site(floc, f.line);
        let body = cov_instrument_node(f.body);
        if lsite != "" { body = cov_prepend(body, lsite, f.line, f.col); };
        if site != "" { body = cov_prepend(body, site, f.line, f.col); };
        let nf: Func = { ...f, body: body };
        return nf;
    };
    if k == K.decl {
        let d = node as Decl;
        let nv = cov_instrument_node(d.v);
        let nd: Decl = { ...d, v: nv };
        return nd;
    };
    if k == K.kw_if { return cov_instrument_if(node as If); };
    if k == K.kw_while || k == K.kw_for || k == K.kw_foreach || k == K.forrange {
        return cov_instrument_loop(node);
    };
    if k == K.bin { return cov_instrument_bin(node as Bin); };
    if k == K.id || k == K.num || k == K.str || k == K.bstr || k == K.char || k == K.bool || k == K.void || k == K.bignum {
        return node;
    };
    node_schema.node_map_children(node, (c: Node) => cov_instrument_node(c))
};

def instrument_block(ast: Block) -> Block {
    if !cov_worker { return ast; };
    cov_locs = {};
    let b = cov_instrument_block(ast);
    b
};

def coverage_site(line: long, col: long, kind: str) -> str {
    cov_site_at(cov_loc(line), line, col, kind)
};

def scan_source(file: str, src: str) -> [CovSite] {
    cov_scan_source(file, src)
};

def instrument_ast(nodes: [Node]) -> [Node] {
    if !cov_worker { return nodes; };
    cov_locs = {};
    let out: [Node] = [];
    for n in nodes { out += cov_instrument_node(n); };
    out
};

// ── event merge and reports ──────────────────────────────────────────────

def cov_hits_from_events(event_paths: [str]) -> {str => bool} {
    let hits: {str => bool} = {};
    for p in event_paths {
        if p == "" { continue; };
        let text = cov_read(p);
        let lines = split(text, "\n");
        for i in 0..len(lines) {
            let l = lines[i];
            if l.ends_with("\r") { l = l[:len(l) - 1]; };
            if l.starts_with("C\t") {
                let id = l[2:];
                if id != "" { hits[id] = true; };
            };
        };
    };
    hits
};

def cov_report_from_hits(sites: [CovSite], hits: {str => bool}, complete: bool) -> CovReport {
    let files: [CovFile] = [];
    let file_order: [str] = [];
    let file_sites: {str => [CovSite]} = {};
    for s in sites {
        let f = cov_display(s.file);
        if !(f in file_sites) {
            file_order += f;
            let empty: [CovSite] = [];
            file_sites[f] = empty;
        };
        let fsites: [CovSite] = [];
        if let some(cur) = file_sites[f] { fsites = cur; };
        fsites += s;
        file_sites[f] = fsites;
    };
    let covn = 0; let totn = 0;
    let lc = 0; let lt = 0;
    let fc = 0; let ft = 0;
    let bc = 0; let bt = 0;
    for f in file_order {
        let fsites: [CovSite] = [];
        if let some(cur) = file_sites[f] { fsites = cur; };
        let fc0 = 0; let ft0 = 0;
        let lcov = 0; let ltot = 0;
        let fcov = 0; let ftot0 = 0;
        let bcov = 0; let btot = 0;
        let missing_lines: [long] = [];
        let missing_paths: [str] = [];
        for s in fsites {
            let hit = s.id in hits;
            if hit { fc0++; } else {
                if s.kind == "line" { missing_lines += s.line; }
                else {
                    missing_paths += s.kind + " " + s.line as str + ":" + s.col as str
                        + "-" + s.end_line as str + ":" + s.end_col as str;
                };
            };
            ft0++;
            if s.kind == "line" {
                ltot++;
                if hit { lcov++; };
            } else if s.kind == "func" {
                ftot0++;
                if hit { fcov++; };
            } else {
                btot++;
                if hit { bcov++; };
            };
        };
        // sort missing line numbers and compress into ranges
        let m = missing_lines;
        let i = 1;
        while i < len(m) {
            let v = m[i];
            let j = i - 1;
            while j >= 0 && m[j] > v { m[j + 1] = m[j]; j--; };
            m[j + 1] = v;
            i++;
        };
        let ranges: [str] = [];
        let k = 0;
        while k < len(m) {
            let start = m[k];
            let last = start;
            k++;
            while k < len(m) && (m[k] == last + 1 || m[k] == last) {
                last = m[k];
                k++;
            };
            if start == last { ranges += start as str; }
            else { ranges += start as str + "-" + last as str; };
        };
        ranges += missing_paths;
        files += { file: f, covered: fc0, total: ft0, missing: ranges, incomplete: !complete };
        covn += fc0; totn += ft0;
        lc += lcov; lt += ltot;
        fc += fcov; ft += ftot0;
        bc += bcov; bt += btot;
    };
    { files, covered: covn, total: totn, lines_covered: lc, lines_total: lt,
      funcs_covered: fc, funcs_total: ft, branches_covered: bc, branches_total: bt, complete }
};

def cov_report(inventory_path: str, event_paths: [str], incomplete_events: [str]) -> CovReport {
    let sites = read_inventory(inventory_path);
    let hits = cov_hits_from_events(event_paths);
    cov_report_from_hits(sites, hits, len(incomplete_events) == 0)
};

def cov_pct(c: long, t: long) -> str {
    if t <= 0 { return "n/a"; };
    let tenths = (c * 1000) / t;
    (tenths / 10) as str + "." + (tenths % 10) as str + "%"
};

def cov_pad(s: str, w: long) -> str {
    if len(s) >= w { return s; };
    s + " ".repeat(w - len(s))
};

def cov_render(r: CovReport) -> str {
    let out = "";
    if !r.complete { out += "incomplete worker data: some workers did not finish; unreported sites are not assumed uncovered\n"; };
    out += "Coverage\n";
    for f in r.files {
        out += "  " + cov_pad(f.file, 29) + " " + f.covered as str + "/" + f.total as str + " sites"
            + (if f.incomplete { " (incomplete)" } else { "" }) + "\n";
        if len(f.missing) > 0 {
            let miss = "";
            for i in 0..len(f.missing) {
                if i > 0 { miss += ", "; };
                miss += f.missing[i];
            };
            out += "  missing " + miss + "\n";
        };
    };
    out += "Total: " + r.covered as str + "/" + r.total as str + " sites; "
        + r.lines_covered as str + "/" + r.lines_total as str + " lines (" + cov_pct(r.lines_covered, r.lines_total) + "), "
        + r.funcs_covered as str + "/" + r.funcs_total as str + " functions (" + cov_pct(r.funcs_covered, r.funcs_total) + "), "
        + r.branches_covered as str + "/" + r.branches_total as str + " branches (" + cov_pct(r.branches_covered, r.branches_total) + ")\n";
    out
};

def cov_json_esc(s: str) -> str {
    let out = "";
    for i in 0..len(s) {
        let c = s[i];
        if c == '\\' { out += "\\\\"; }
        else if c == '"' { out += "\\\""; }
        else if c == '\n' { out += "\\n"; }
        else if c == '\r' { out += "\\r"; }
        else if c == '\t' { out += "\\t"; }
        else { out += s[i:i + 1]; };
    };
    out
};

def cov_render_json(r: CovReport) -> str {
    let out = "{\"complete\":" + (if r.complete { "true" } else { "false" })
        + ",\"lines_covered\":" + r.lines_covered as str + ",\"lines_total\":" + r.lines_total as str
        + ",\"functions_covered\":" + r.funcs_covered as str + ",\"functions_total\":" + r.funcs_total as str
        + ",\"branches_covered\":" + r.branches_covered as str + ",\"branches_total\":" + r.branches_total as str
        + ",\"files\":[";
    for fi in 0..len(r.files) {
        let f = r.files[fi];
        if fi > 0 { out += ","; };
        out += "{\"file\":\"" + cov_json_esc(f.file) + "\",\"covered\":" + f.covered as str
            + ",\"total\":" + f.total as str + ",\"incomplete\":" + (if f.incomplete { "true" } else { "false" })
            + ",\"missing\":[";
        for mi in 0..len(f.missing) {
            if mi > 0 { out += ","; };
            out += "\"" + cov_json_esc(f.missing[mi]) + "\"";
        };
        out += "]}";
    };
    out + "]}"
};

def finish(inventory_path: str, event_paths: [str], incomplete_events: [str]) -> str {
    cov_render(cov_report(inventory_path, event_paths, incomplete_events))
};

def finish_json(inventory_path: str, event_paths: [str], incomplete_events: [str]) -> str {
    cov_render_json(cov_report(inventory_path, event_paths, incomplete_events))
};

export { CovSite, CovFile, CovReport, prepare, finish, finish_json,
    coverage_configure_worker, coverage_site, cov_worker, instrument_ast, instrument_block,
    cov_lookup, cov_report, cov_render, cov_render_json };
