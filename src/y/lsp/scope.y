// scope.y -- what is declared where, and what is visible from where.
//
// Build a lexical index from scan.y's spans, walking out from the cursor
// through enclosing blocks to the top level and imports. Details here are
// declarations as written. Inferred types and binding identities come from
// the compiler, not from these spans.

import scan from "./scan.y";
import pos from "./pos.y";

// ── what a declaration is ───────────────────────────────────────────────

const D_DEF = 1;
const D_LET = 2;
const D_CONST = 3;
const D_PARAM = 4;
const D_TYPE = 5;
const D_IMPORT = 6;
const D_SELF = 7;
const D_SELECTED = 8;
const D_METHOD = 9;
const D_TPARAM = 10;
const D_PROPERTY = 11;

type IdxDecl = {
    name: str,
    kind: long,
    file: str,            // the path this declaration is in
    line: long,           // 0-based, of the NAME
    ch: long,
    end_line: long,       // the whole construct, for "reveal range"
    end_ch: long,
    detail: str,          // as written: "(x: long) -> long", or ": long"
    doc: str,             // the comment lines immediately above, joined
    depth: long,          // brace depth at the declaration; 0 is top level
    // A packed LSP (line, character) where this scope begins, or -1 at top
    // level. Packed in the SAME 0-based convention as `line`/`ch` above -- see
    // index_src's `opens` for why that is worth saying.
    scope_start: long,
    // The packed position at which that scope CLOSES, or -1 while it is still
    // open. Resolved once per index in a post-pass rather than looked up per
    // question: `nav.in_scope` asked `scope_end` for every candidate of every
    // lookup, and the highlighter asks about EVERY identifier, so the cost was
    // proportional to (identifiers x declarations of that name) -- 2.0 s on
    // `src/y/native.y`, where `st` alone has hundreds.
    //
    // It cannot be filled in while the index is built, because a scope's end is
    // only known when its `}` is reached and declarations are recorded on the way
    // in. The post-pass walks `decls` once, which is linear in the file.
    scope_end: long,
    order: long           // source order, for "declared before this use"
};

// The whole index for one file.
type FileIdx = {
    path: str,
    decls: [IdxDecl],
    imports: { str => ImportSpec },
    // Every scope in the file, innermost last: the stack of open braces with
    // the position each block opened at. Packed like `scope_start`, and in the
    // same 0-based LSP convention -- a packed position is only comparable with
    // another packed position, and this one is compared against IdxDecl.line
    // and .ch by nav.in_scope.
    opens: [long],
    // Every scope that has CLOSED, as packed LSP positions in pairs:
    // start, end, start, end, ... in the order the braces closed. Kept because
    // `opens` alone cannot answer "is this use still inside that scope" -- the
    // stack is popped at the `}` and the information is gone. Without it a name
    // declared inside one function stayed visible for the rest of the file, and
    // `println(shared)` after a function that had its own `shared` resolved to
    // the wrong declaration (scope.y's in_params comment has the other half).
    closed: [long],
    // The same pairs as a start -> end map, because `closed` cannot be searched:
    // it is in the order the braces CLOSED, so the starts are not ascending and a
    // binary search over them would be wrong. `scope_end` therefore walked all
    // ~7,000 entries per call, and `nav.in_scope` calls it once per candidate per
    // lookup -- invisible when a completion asked once, and 2.3 s for the
    // highlighter's pass over every identifier in `src/y/native.y`.
    //
    // Built here rather than in the caller so every consumer gets it: completion,
    // go-to-definition and hover all call `in_scope` too.
    scope_ends: { long => long }
};

// The packed end of the scope that begins at `start`, or -1 if it has not
// closed (or `start` is -1, meaning top level, which never ends).
def scope_end(ends: { long => long }, start: long) -> long {
    let out = -1;
    if (start >= 0) {
        let got = ends[start];
        if is_some(got) { out = got !; };
    };
    out
}

// The start -> end map for a `closed` pair list. A scope that has not closed has
// no entry, which is the -1 `scope_end` returns and `in_scope` reads as "still
// open".
def scope_end_map(closed: [long]) -> { long => long } {
    let out: { long => long } = {};
    let i = 0;
    while (i + 1 < len(closed)) {
        out[closed[i]] = closed[i + 1];
        i = i + 2;
    };
    out
};

// ── the documentation comment above a declaration ───────────────────────
//
// The lines immediately above it that are all comments, blank lines skipped once
// at most. It is what makes a completion item's `documentation` worth showing,
// and it is worth getting right in the common case (a doc comment directly above)
// rather than the general one.
// `d` is the caller's SrcDoc, passed in rather than rebuilt here: doc_above
// walks upward one line at a time and pos.doc_of re-reads the whole buffer, so
// deriving it from `src` inside the loop rebuilt the index once per line of
// doc comment above every declaration in the file.
def doc_above(src: str, line: long, d: SrcDoc) -> str {
    let out: [str] = [];
    // `line` is 0-based; the comment lines are at line-1, line-2, ...
    let k = line - 1;
    let blanks = 0;
    // Walking up through a block comment. The test for a continuation line has
    // to run on the RAW line: `trim_both` eats the leading space, so ` * foo`
    // becomes `* foo` and can never match ` *` -- which is why a multi-line
    // `/** ... */` contributed an empty doc until this walked the raw text.
    let inblock = false;
    let go = true;
    while (go && k >= 0) {
        let text = pos.doc_line(d, k + 1);
        let t = trim_both(text);
        let star = first_is_star(text);
        let closes = t[:2] == "/*" || t[:len(t)] == "*/" ||
            (len(t) >= 2 && t[len(t) - 2:len(t)] == "*/");
        if (t == "") {
            blanks = blanks + 1;
            if (blanks > 1) { go = false; }
        } else if (t[:2] == "//") {
            let body = trim_both(t[2:]);
            // drop a leading "Name:" or "Name --" so the tooltip is not
            // "f -- does a thing" when the signature already says `f`
            let cut = 0;
            let colon = index_of(body, ":");
            let dash = index_of(body, " --");
            if (colon > 0 && colon < 24 && is_nameish(body[:colon])) { cut = colon + 1; }
            else if (dash > 0 && dash < 24 && is_nameish(body[:dash])) { cut = dash + 3; }
            let piece = trim_both(body[cut:]);
            out += piece;
        } else if (inblock || t[:2] == "/*" || (star && closes)) {
            // a block comment: the opus line, a continuation, or the closer. The
            // FIRST line above the declaration has to look like the end of one
            // (`*/`), so a `*p = 1;` statement above a def is not mistaken for a
            // doc line.
            let opens = t[:2] == "/*";
            let body = t;
            if (body[:2] == "/*") { body = body[2:]; }
            if (body[:1] == "*") { body = body[1:]; }
            if (body[:1] == " ") { body = body[1:]; }
            out += trim_both(trim_end_star(body));
            if (opens) { go = false; } else { inblock = true; };
        } else {
            go = false;
        }
        k = k - 1;
    }
    // the lines came out bottom-up
    let rev: [str] = [];
    let i = len(out) - 1;
    while (i >= 0) { rev += out[i]; i = i - 1; }
    let text = join(rev, "\n");
    trim_both(text)
}

// Is the first non-blank byte of a raw line `*`? A block comment's continuation
// lines have one, and `trim_both` would have removed the space that says so.
def first_is_star(text: str) -> bool {
    let i = 0;
    while (i < len(text) && (byte_at(text, i) == 32 || byte_at(text, i) == 9)) { i = i + 1; };
    i < len(text) && byte_at(text, i) == 42
};

// Whether `s` looks like a bare name, so "f --" is a label and "the thing --" is
// prose.
def is_nameish(s: str) -> bool {
    let ok = s != "" && len(s) <= 24;
    let i = 0;
    while (ok && i < len(s)) {
        let c = byte_at(s, i);
        if (!((c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95)) {
            ok = false;
        }
        i = i + 1;
    }
    ok
}

def trim_both(s: str) -> str {
    let a = 0;
    let b = len(s);
    let go = true;
    while (go && a < b) {
        let c = byte_at(s, a);
        if (c == 32 || c == 9 || c == 10 || c == 13) { a = a + 1; } else { go = false; }
    }
    go = true;
    while (go && b > a) {
        let c = byte_at(s, b - 1);
        if (c == 32 || c == 9 || c == 10 || c == 13) { b = b - 1; } else { go = false; }
    }
    s[a:b]
}

// Drop the `*/` (or a lone `/`) a block comment's last line ends with, then a
// trailing `*` left by a ` */` line: a one-line `/** doc */` must read as
// `doc`, not `doc *`.
def trim_end_star(s: str) -> str {
    let t = s;
    let n = len(t);
    if (n >= 2 && byte_at(t, n - 2) == 42 && byte_at(t, n - 1) == 47) {
        t = t[0:n - 2];
    } else if (n > 0 && byte_at(t, n - 1) == 47) {
        t = t[0:n - 1];
    };
    t = trim_both(t);
    let m = len(t);
    if (m > 0 && byte_at(t, m - 1) == 42) { t = trim_both(t[0:m - 1]); };
    t
}

// ── the pass ────────────────────────────────────────────────────────────

// Index one file's source.
// Is this span the single punctuation character `c`?
//
// Compared by BYTE, not by `src[s.off:s.end] == "("`. The slice allocates, and
// in_params walks up to 80 spans back for every identifier it is asked about:
// over src/y that is millions of one-character allocations, and nothing in this
// program frees.
def is_char(s: Span, src: str, c: byte) -> bool {
    let out = false;
    if (s.end - s.off == 1) {
        if (byte_at(src, s.off) == c) { out = true; };
    };
    out
}

// The punctuations the walks below look for, as bytes. Written as numbers
// because a '(' literal reads as a character and these are compared as bytes,
// and a reader should not have to work out which.
const CH_COMMA = 44;
const CH_LP = 40;
const CH_RP = 41;
const CH_LB = 91;
const CH_RB = 93;
const CH_LC = 123;
const CH_RC = 125;
const CH_SEMI = 59;

// Could span `i` be a parameter NAME? One step back: a parameter is always
// immediately after a `(` or a `,`.
//
// The guard is not an optimisation, it is what makes the pass finish. Called for
// every identifier in a file, `in_params` is ~2.2M calls over src/y, and it is
// the runtime's FRAMES that exhaust the heap (nothing here frees): with no
// guard at all, `index_src` reported "out of memory" on parser.y having indexed
// eight parameters. One step back rejects all but the identifiers that really
// can be parameters, so `in_params` runs a few hundred times per file.
def maybe_param(sps: [Span], src: str, i: long) -> bool {
    let out = false;
    if (i > 0) {
        let p = sps[i - 1];
        if (is_char(p, src, CH_LP) || is_char(p, src, CH_COMMA)) { out = true; };
    };
    out
}

// The named receiver spellings are `T`, `module.T`, and generic `T<...>`.
// A function literal has no identifier and second parameter list after its `)`.
def method_name_span(sps: [Span], src: str, i: long) -> long {
    if (i < 0 || i + 7 >= len(sps) || !is_char(sps[i + 1], src, CH_LP) ||
        scan_word(src, sps[i]) != "def" || sps[i + 2].kind != scan.K_ident ||
        !is_char(sps[i + 3], src, ':')) { return -1; };
    let j = i + 5;
    if (is_char(sps[j], src, '.')) { j += 2; };
    if (j < len(sps) && sps[j].kind == scan.K_operator && src[sps[j].off] == '<' && sps[j].end - sps[j].off == 1) {
        let depth = 1;
        j++;
        while (j < len(sps) && depth > 0) {
            if (sps[j].kind == scan.K_operator) {
                let at = sps[j].off;
                let end = sps[j].end;
                if (end - at == 1 && src[at] == '<') { depth++; }
                else {
                    let k = at;
                    while (k < end && src[k] == '>') { depth--; k++; };
                };
            };
            j++;
        };
    };
    if j >= len(sps) || !is_char(sps[j], src, CH_RP) { return -1 }
    let name = scope_next_code(sps, j);
    if name < len(sps) && sps[name].kind == scan.K_contextual {
        let word = scan_word(src, sps[name]);
        if word == "get" || word == "set" { name = scope_next_code(sps, name) }
    }
    if name >= len(sps) || !(sps[name].kind == scan.K_ident || operator_span(sps, src, name)) { return -1 }
    let lp = scope_next_code(sps, name);
    if lp < len(sps) && is_char(sps[lp], src, CH_LP) { name } else { -1 }
}

// The scanner keeps ordinary methods called get() and set() as identifiers.
def scope_accessor(sps: [Span], src: str, name: long) -> str {
    let prev = scope_prev_code(sps, name);
    if prev < 0 || sps[prev].kind != scan.K_contextual { return "" }
    let word = src[sps[prev].off:sps[prev].end];
    if word == "get" || word == "set" { word } else { "" }
}

// Direct fields of a named value record. Unlike a binding, a field is
// visible only through its owner, so never enter it in the lexical index.
def value_fields(sps: [Span], src: str, name: long) -> [long] {
    let out: [long] = [];
    let eq = scope_next_code(sps, name);
    if eq >= len(sps) || !is_char(sps[eq], src, '=') { return out }
    let form = scope_next_code(sps, eq);
    if form >= len(sps) || sps[form].kind != scan.K_contextual || scan_word(src, sps[form]) != "value" { return out }
    let open = scope_next_code(sps, form);
    if open >= len(sps) || !is_char(sps[open], src, '{') { return out }
    let depth = 1;
    for j in open + 1..len(sps) {
        let s = sps[j];
        if is_char(s, src, '{') { depth++ }
        else if is_char(s, src, '}') {
            depth--;
            if !depth { break }
        } else if depth == 1 && s.kind == scan.K_ident {
            let colon = scope_next_code(sps, j);
            if colon < len(sps) && is_char(sps[colon], src, ':') { out += j }
        }
    }
    out
}

// `def (a: T) + (b: T)` and `def -(a: T)` name an operator (parser.y
// OPERATORS). Compared byte by byte: workspace_scan allows no allocation.
def operator_span(sps: [Span], src: str, i: long) -> bool {
    if i >= len(sps) || sps[i].kind != scan.K_operator { return false }
    let at = sps[i].off;
    let n = sps[i].end - at;
    let c = src[at] as long;
    if n == 1 { return c == '+' || c == '-' || c == '*' || c == '/' || c == '%' || c == '&' || c == '|' || c == '^' || c == '~' || c == '<' }
    let same = src[at + 1] == src[at] && (n == 2 || src[at + 2] == src[at]);
    same && (n == 2 && c == '<' || (n == 2 || n == 3) && c == '>')
}

def index_src(src: str, path: str) -> FileIdx {
    index_spans(src, path, scan.scan(src))
}

def scope_prev_code(sps: [Span], i: long) -> long {
    let p = i - 1;
    while p >= 0 && (sps[p].kind == scan.K_comment || sps[p].kind == scan.K_doc) { p-- }
    p
}

def scope_next_code(sps: [Span], i: long) -> long {
    let n = i + 1;
    while n < len(sps) && (sps[n].kind == scan.K_comment || sps[n].kind == scan.K_doc) { n++ }
    n
}

def scope_skip_angles_back(sps: [Span], src: str, j: long) -> long {
    if j < 0 || sps[j].kind != scan.K_operator { return -1 }
    let end = sps[j].end;
    if src[end - 1] != '>' { return -1 }
    let depth = 0;
    let k = j;
    while k >= 0 {
        if sps[k].kind == scan.K_operator {
            let a = sps[k].off;
            let b = sps[k].end;
            if b - a == 1 && src[a] == '<' {
                depth--;
                if depth == 0 { return k - 1 }
            } else {
                let p = a;
                while p < b && src[p] == '>' { depth++; p++ }
            }
        } else if is_char(sps[k], src, CH_SEMI) || is_char(sps[k], src, CH_LC) || is_char(sps[k], src, CH_RC) {
            return -1
        }
        k--
    };
    -1
}

def scope_expr_end(sps: [Span], src: str, start: long, d: SrcDoc) -> long {
    let depth = 0;
    let i = start;
    let last = start;
    while i < len(sps) {
        let s = sps[i];
        if s.kind == scan.K_punct {
            let c = byte_at(src, s.off);
            if c == CH_LP || c == CH_LB || c == CH_LC { depth++ }
            else if c == CH_RP || c == CH_RB || c == CH_RC {
                if depth == 0 { break }
                depth--
            } else if depth == 0 && (c == CH_COMMA || c == CH_SEMI) { break }
        }
        last = i;
        i++
    }
    if last >= len(sps) { return -1 }
    let e = sps[last];
    let ep = pos.doc_to_lsp(d, e.line, e.col);
    pos_key(ep.line, ep.character + (e.end - e.off))
}

def scope_decl_end_key(sps: [Span], src: str, start: long, d: SrcDoc) -> long {
    let cont_ops = ["?", "|", "->"];
    let decl_starts = ["type", "enum", "distinct", "import", "export", "test"];
    let depth = 0;
    let i = start;
    let last = start;
    while i < len(sps) {
        let s = sps[i];
        if s.kind == scan.K_punct {
            let c = byte_at(src, s.off);
            if c == CH_LP || c == CH_LB || c == CH_LC { depth++ }
            else if c == CH_RP || c == CH_RB || c == CH_RC {
                if depth == 0 { break }
                depth--;
                if depth == 0 && c == CH_RC {
                    last = i;
                    let nxt = scope_next_code(sps, i);
                    if nxt < len(sps) && scan_word(src, sps[nxt]) != "extends" &&
                        !(sps[nxt].kind == scan.K_operator && src[sps[nxt].off:sps[nxt].end] in cont_ops) {
                        break
                    }
                }
            } else if depth == 0 && c == CH_SEMI { last = i; break }
        } else if depth == 0 && i > start && s.line > sps[last].line &&
            (s.kind == scan.K_keyword || (s.kind == scan.K_contextual && scan_word(src, s) in decl_starts)) {
            break
        }
        last = i;
        i++
    }
    if last >= len(sps) { return -1 }
    let e = sps[last];
    let ep = pos.doc_to_lsp(d, e.line, e.col);
    pos_key(ep.line, ep.character + (e.end - e.off))
}

def scope_add_tparams(sps: [Span], src: str, lt_i: long, path: str, depth: long, d: SrcDoc,
    decls: [IdxDecl], pending_tparams: [IdxDecl], fixed_end: long) -> long {
    if lt_i >= len(sps) || sps[lt_i].kind != scan.K_operator || src[sps[lt_i].off:sps[lt_i].end] != "<" { return -1 }
    let lp = pos.doc_to_lsp(d, sps[lt_i].line, sps[lt_i].col);
    let pk = pos_key(lp.line, lp.character);
    let ad = 1;
    let j = lt_i + 1;
    while j < len(sps) && ad > 0 {
        let sj = sps[j];
        if sj.kind == scan.K_operator {
            let a = sj.off;
            let b = sj.end;
            if b - a == 1 && src[a] == '<' { ad++ }
            else {
                let p = a;
                while p < b && src[p] == '>' { ad--; p++ }
            }
        } else if ad == 1 && sj.kind == scan.K_ident {
            let prev = scope_prev_code(sps, j);
            if prev >= 0 && (prev == lt_i || is_char(sps[prev], src, CH_COMMA)) {
                let tp = pos.doc_to_lsp(d, sj.line, sj.col);
                let nm = src[sj.off:sj.end];
                let one: IdxDecl = {
                    name: nm, kind: D_TPARAM, file: path,
                    line: tp.line, ch: tp.character,
                    end_line: tp.line, end_ch: tp.character + len(nm),
                    detail: "type parameter", doc: "",
                    depth: depth + 1, scope_start: pk, scope_end: fixed_end, order: j
                };
                decls += one;
                if fixed_end < 0 { pending_tparams += one }
            }
        } else if is_char(sj, src, CH_SEMI) || is_char(sj, src, CH_LC) { return -1 }
        j++
    }
    if ad == 0 { j } else { -1 }
}

def scope_index_receiver_tparams(sps: [Span], src: str, def_i: long, mi: long, path: str, depth: long, d: SrcDoc,
    decls: [IdxDecl], pending_tparams: [IdxDecl]) -> void {
    let lp = pos.doc_to_lsp(d, sps[def_i].line, sps[def_i].col);
    let pk = pos_key(lp.line, lp.character);
    let ad = 0;
    for j in def_i + 4..mi {
        let sj = sps[j];
        if sj.kind == scan.K_operator {
            let a = sj.off;
            let b = sj.end;
            if b - a == 1 && src[a] == '<' { ad++ }
            else {
                let p = a;
                while p < b && src[p] == '>' { ad--; p++ }
            }
        } else if ad == 1 && sj.kind == scan.K_ident {
            let nm = src[sj.off:sj.end];
            if len(nm) == 1 && nm[0] >= 'A' && nm[0] <= 'Z' && !decls.some(x => x.kind == D_TYPE && x.name == nm) {
                let tp = pos.doc_to_lsp(d, sj.line, sj.col);
                let one: IdxDecl = {
                    name: nm, kind: D_TPARAM, file: path,
                    line: tp.line, ch: tp.character,
                    end_line: tp.line, end_ch: tp.character + len(nm),
                    detail: "type parameter", doc: "",
                    depth: depth + 1, scope_start: pk, scope_end: -1, order: j
                };
                decls += one;
                pending_tparams += one
            }
        }
    }
}

def scope_body_brace(sps: [Span], src: str, i: long, paren_depth: long) -> bool {
    if paren_depth > 0 { return false }
    let prev = scope_prev_code(sps, i);
    if prev < 0 { return true }
    let ps = sps[prev];
    let pw = src[ps.off:ps.end];
    if ps.kind == scan.K_operator && pw in ["->", "|", "*", "="] { return false }
    if ps.kind == scan.K_punct && pw in [":", ",", "["] { return false }
    if ps.kind == scan.K_contextual && pw in ["packed", "value", "set", "json"] { return false }
    if prev >= 1 && sps[prev - 1].kind == scan.K_contextual && src[sps[prev - 1].off:sps[prev - 1].end] == "bits" { return false }
    true
}

def index_spans(src: str, path: str, sps: [Span]) -> FileIdx {
    let d = pos.doc_of(src);
    let decls: [IdxDecl] = [];
    let imports: { str => ImportSpec } = {};
    // the stack of open scopes, each a packed position
    let opens: [long] = [];
    // and, as each one closes, where it closed: see FileIdx.closed
    let closed: [long] = [];
    let depth = 0;
    let paren_depth = 0;

    // the pending `def`, so its `}` can close it
    let open_def: [IdxDecl] = [];

    // The parameters of the `def`, loop, `if let`, `catch` or arrow being read,
    // which have no body `{` yet.
    let pending_params: [IdxDecl] = [];
    let pending_tparams: [IdxDecl] = [];
    let tparam_body: { long => long } = {};
    let arrow_prev_punct = ["(", ",", "[", ":"];
    let arrow_prev_op = ["=", "?"];
    let cond_kws = ["if", "while"];

    let i = 0;
    while (i < len(sps)) {
        let s = sps[i];

        if (s.kind == scan.K_punct && src[s.off:s.end] == "(") {
            paren_depth = paren_depth + 1;
            i = i + 1;
        } else if (s.kind == scan.K_punct && src[s.off:s.end] == ")") {
            if (paren_depth > 0) { paren_depth = paren_depth - 1; };
            i = i + 1;
        } else if (s.kind == scan.K_punct && src[s.off:s.end] == ";") {
            if (paren_depth == 0) {
                pending_params = [];
                if (len(pending_tparams) > 0) {
                    let sp_end = pos.doc_to_lsp(d, s.line, s.col);
                    let ek = pos_key(sp_end.line, sp_end.character + 1);
                    for tp in pending_tparams { tp.scope_end = ek }
                    pending_tparams = [];
                };
            };
            i = i + 1;
        } else if (s.kind == scan.K_punct && src[s.off:s.end] == "{") {
            depth = depth + 1;
            let op = pos.doc_to_lsp(d, s.line, s.col);
            let pk = pos_key(op.line, op.character);
            opens += pk;
            if (scope_body_brace(sps, src, i, paren_depth)) {
                if (len(pending_params) > 0) {
                    let q = 0;
                    while (q < len(pending_params)) {
                        pending_params[q].scope_start = pk;
                        q = q + 1;
                    };
                    pending_params = [];
                };
                if (len(pending_tparams) > 0) {
                    for tp in pending_tparams { tparam_body[tp.scope_start] = pk }
                    pending_tparams = [];
                };
            };
            i = i + 1;
        } else if (s.kind == scan.K_punct && src[s.off:s.end] == "}") {
            depth = depth - 1;
            if (len(opens) > 0) {
                let started = opens[len(opens) - 1];
                opens = opens[0:len(opens) - 1];
                let cl = pos.doc_to_lsp(d, s.line, s.col);
                closed += started;
                closed += pos_key(cl.line, cl.character);
            };
            if (len(open_def) > 0) {
                let fin = open_def[len(open_def) - 1];
                open_def = open_def[0:len(open_def) - 1];
                let e = pos.doc_to_lsp(d, s.line, s.col);
                fin.end_line = e.line;
                fin.end_ch = e.character;
            }
            i = i + 1;
        } else if (s.kind == scan.K_operator && src[s.off:s.end] == "=>") {
            let prev = scope_prev_code(sps, i);
            let nxt = scope_next_code(sps, i);
            let body_brace = nxt < len(sps) && is_char(sps[nxt], src, CH_LC);
            let end_k = body_brace ? -1 : scope_expr_end(sps, src, nxt, d);
            let p_before = prev > 0 ? scope_prev_code(sps, prev) : -1;
            let is_catch = p_before >= 0 && sps[p_before].kind == scan.K_contextual && src[sps[p_before].off:sps[p_before].end] == "catch";
            if !is_catch && prev >= 0 {
                let arrow_ids: [long] = [];
                if sps[prev].kind == scan.K_ident {
                    let nm = src[sps[prev].off:sps[prev].end];
                    let ok_prev = p_before < 0 || (sps[p_before].kind == scan.K_punct && src[sps[p_before].off:sps[p_before].end] in arrow_prev_punct) ||
                        (sps[p_before].kind == scan.K_operator && src[sps[p_before].off:sps[p_before].end] in arrow_prev_op) ||
                        (sps[p_before].kind == scan.K_keyword && src[sps[p_before].off:sps[p_before].end] == "return");
                    if ok_prev && nm != "_" && len(nm) > 0 && !(nm[0] >= 'A' && nm[0] <= 'Z') { arrow_ids += prev }
                } else if is_char(sps[prev], src, CH_RP) {
                    let pd = 1;
                    let k = prev - 1;
                    while k >= 0 && pd > 0 {
                        if is_char(sps[k], src, CH_RP) { pd++ }
                        else if is_char(sps[k], src, CH_LP) { pd-- }
                        k--
                    }
                    let lp_i = k + 1;
                    let before_lp = scope_prev_code(sps, lp_i);
                    let not_call = before_lp < 0 || !(sps[before_lp].kind == scan.K_ident || (sps[before_lp].kind == scan.K_keyword && src[sps[before_lp].off:sps[before_lp].end] == "def"));
                    if pd == 0 && not_call {
                        let inner = lp_i + 1;
                        let valid = true;
                        let sub_d = 0;
                        let expect_name = true;
                        while inner < prev && valid {
                            let si = sps[inner];
                            if si.kind == scan.K_comment || si.kind == scan.K_doc { inner++; continue }
                            if sub_d == 0 && expect_name {
                                if si.kind == scan.K_ident {
                                    let nxt_c = scope_next_code(sps, inner);
                                    if nxt_c == prev || is_char(sps[nxt_c], src, CH_COMMA) || is_char(sps[nxt_c], src, ':') {
                                        if src[si.off:si.end] != "_" { arrow_ids += inner }
                                        expect_name = false
                                    } else { valid = false }
                                } else { valid = false }
                            } else if is_char(si, src, CH_LP) || is_char(si, src, CH_LB) || is_char(si, src, CH_LC) {
                                sub_d++
                            } else if is_char(si, src, CH_RP) || is_char(si, src, CH_RB) || is_char(si, src, CH_RC) {
                                sub_d--
                            } else if sub_d == 0 && is_char(si, src, CH_COMMA) {
                                expect_name = true
                            }
                            inner++
                        }
                        if !valid { arrow_ids = [] }
                    }
                }
                for ai in arrow_ids {
                    let sa = sps[ai];
                    let nm = src[sa.off:sa.end];
                    let ap = pos.doc_to_lsp(d, sa.line, sa.col);
                    let one: IdxDecl = {
                        name: nm, kind: D_PARAM, file: path,
                        line: ap.line, ch: ap.character,
                        end_line: ap.line, end_ch: ap.character + len(nm),
                        detail: param_detail(sps, src, ai), doc: "",
                        depth: depth + 1, scope_start: body_brace ? -1 : pos_key(ap.line, ap.character),
                        scope_end: end_k, order: ai
                    };
                    decls += one;
                    if body_brace { pending_params += one }
                }
            }
            i = i + 1;
        } else {
            let w = scan_word(src, s);
            if (w == "def") {
                pending_params = [];
                pending_tparams = [];
                if (i + 2 < len(sps) && sps[i + 1].kind == scan.K_contextual && src[sps[i + 1].off:sps[i + 1].end] == "new" && sps[i + 2].kind == scan.K_ident) {
                    let lt = scope_next_code(sps, i + 2);
                    if lt < len(sps) && sps[lt].kind == scan.K_operator && src[sps[lt].off:sps[lt].end] == "<" {
                        let _ = scope_add_tparams(sps, src, lt, path, depth, d, decls, pending_tparams, -1);
                    }
                    i = i + 3;
                    continue
                }
                let mi = method_name_span(sps, src, i);
                let kind = mi >= 0 && scope_accessor(sps, src, mi) != "" ? D_PROPERTY : D_METHOD;
                let dd = if (mi >= 0) { decl_after(sps, src, mi - 1, path, kind, depth, opens, d) }
                    else { decl_after(sps, src, i, path, D_DEF, depth, opens, d) };
                if (is_some(dd)) {
                    let one = dd !;
                    one.doc = doc_above(src, s.line - 1, d);
                    if mi >= 0 && kind == D_METHOD && one.detail.starts_with("(") {
                        let receiver = src[sps[i + 2].off:sps[scope_prev_code(sps, mi)].off];
                        let separator = one.detail.starts_with("()") ? "" : ", ";
                        one.detail = "(" + receiver + separator + one.detail[1:]
                    }
                    if mi >= 0 { scope_index_receiver_tparams(sps, src, i, mi, path, depth, d, decls, pending_tparams) }
                    let name_idx = mi >= 0 ? mi : i + 1;
                    let lt = scope_next_code(sps, name_idx);
                    if lt < len(sps) && sps[lt].kind == scan.K_operator && src[sps[lt].off:sps[lt].end] == "<" {
                        let _ = scope_add_tparams(sps, src, lt, path, depth, d, decls, pending_tparams, -1);
                    }
                    decls += one;
                    open_def += one;
                    i = i + 2;
                } else { i = i + 1; }
            } else if (w == "ndef") {
                pending_params = [];
                pending_tparams = [];
                let dd = decl_after(sps, src, i, path, D_DEF, depth, opens, d);
                if (is_some(dd)) {
                    let one = dd !;
                    one.doc = doc_above(src, s.line - 1, d);
                    let lt = scope_next_code(sps, i + 1);
                    if lt < len(sps) && sps[lt].kind == scan.K_operator && src[sps[lt].off:sps[lt].end] == "<" {
                        let _ = scope_add_tparams(sps, src, lt, path, depth, d, decls, pending_tparams, -1);
                    }
                    decls += one;
                    i = i + 2;
                } else { i = i + 1; }
            } else if (w == "let" || w == "const") {
                let k = D_LET;
                if (w == "const") { k = D_CONST; }
                let prev = scope_prev_code(sps, i);
                let cond_let = w == "let" && prev >= 0 && sps[prev].kind == scan.K_keyword &&
                    src[sps[prev].off:sps[prev].end] in cond_kws;
                let bound = pattern_names(sps, src, i + 1);
                if len(bound) > 0 {
                    for n in bound {
                        if let some(one) = decl_after(sps, src, n - 1, path, k, cond_let ? depth + 1 : depth, opens, d) {
                            one.detail = "";
                            if cond_let { one.scope_start = -1; pending_params += one }
                            decls += one
                        }
                    }
                    i = bound[len(bound) - 1] + 1;
                    continue
                }
                let dd = decl_after(sps, src, i, path, k, cond_let ? depth + 1 : depth, opens, d);
                if is_some(dd) {
                    let one = dd !;
                    one.doc = doc_above(src, s.line - 1, d);
                    if cond_let { one.scope_start = -1; pending_params += one }
                    decls += one;
                    i = i + 2;
                } else { i = i + 1; }
            } else if (w == "for" && i + 1 < len(sps) && sps[i + 1].kind == scan.K_ident) {
                let v1 = sps[i + 1];
                let nm1 = src[v1.off:v1.end];
                if nm1 != "_" {
                    let p1 = pos.doc_to_lsp(d, v1.line, v1.col);
                    let one: IdxDecl = {
                        name: nm1, kind: D_LET, file: path,
                        line: p1.line, ch: p1.character,
                        end_line: p1.line, end_ch: p1.character + len(nm1),
                        detail: "", doc: "", depth: depth + 1, scope_start: -1, scope_end: -1, order: i + 1
                    };
                    decls += one;
                    pending_params += one
                }
                if i + 3 < len(sps) && is_char(sps[i + 2], src, CH_COMMA) && sps[i + 3].kind == scan.K_ident {
                    let v2 = sps[i + 3];
                    let nm2 = src[v2.off:v2.end];
                    if nm2 != "_" {
                        let p2 = pos.doc_to_lsp(d, v2.line, v2.col);
                        let two: IdxDecl = {
                            name: nm2, kind: D_LET, file: path,
                            line: p2.line, ch: p2.character,
                            end_line: p2.line, end_ch: p2.character + len(nm2),
                            detail: "", doc: "", depth: depth + 1, scope_start: -1, scope_end: -1, order: i + 3
                        };
                        decls += two;
                        pending_params += two
                    }
                    i = i + 4;
                } else { i = i + 2; }
            } else if (w == "foreach" && i + 2 < len(sps) && is_char(sps[i + 1], src, CH_LP) && sps[i + 2].kind == scan.K_ident) {
                let v1 = sps[i + 2];
                let nm1 = src[v1.off:v1.end];
                let has_second = i + 4 < len(sps) && is_char(sps[i + 3], src, CH_COMMA) && sps[i + 4].kind == scan.K_ident;
                let in_i = has_second ? i + 5 : i + 3;
                if in_i < len(sps) && sps[in_i].kind == scan.K_keyword && src[sps[in_i].off:sps[in_i].end] == "in" {
                    if nm1 != "_" {
                        let p1 = pos.doc_to_lsp(d, v1.line, v1.col);
                        let one: IdxDecl = {
                            name: nm1, kind: D_LET, file: path,
                            line: p1.line, ch: p1.character,
                            end_line: p1.line, end_ch: p1.character + len(nm1),
                            detail: "", doc: "", depth: depth + 1, scope_start: -1, scope_end: -1, order: i + 2
                        };
                        decls += one;
                        pending_params += one
                    }
                    if has_second {
                        let v2 = sps[i + 4];
                        let nm2 = src[v2.off:v2.end];
                        if nm2 != "_" {
                            let p2 = pos.doc_to_lsp(d, v2.line, v2.col);
                            let two: IdxDecl = {
                                name: nm2, kind: D_LET, file: path,
                                line: p2.line, ch: p2.character,
                                end_line: p2.line, end_ch: p2.character + len(nm2),
                                detail: "", doc: "", depth: depth + 1, scope_start: -1, scope_end: -1, order: i + 4
                            };
                            decls += two;
                            pending_params += two
                        }
                    }
                    paren_depth = paren_depth + 1;
                    i = in_i + 1;
                } else { i = i + 1; }
            } else if (s.kind == scan.K_contextual && w == "catch" && i + 1 < len(sps) && sps[i + 1].kind == scan.K_ident) {
                let ev = sps[i + 1];
                let nm = src[ev.off:ev.end];
                let arrow_i = scope_next_code(sps, i + 1);
                if nm != "_" && arrow_i < len(sps) && sps[arrow_i].kind == scan.K_operator && src[sps[arrow_i].off:sps[arrow_i].end] == "=>" {
                    let body_i = scope_next_code(sps, arrow_i);
                    let body_brace = body_i < len(sps) && is_char(sps[body_i], src, CH_LC);
                    let ep = pos.doc_to_lsp(d, ev.line, ev.col);
                    let end_k = body_brace ? -1 : scope_expr_end(sps, src, body_i, d);
                    let one: IdxDecl = {
                        name: nm, kind: D_LET, file: path,
                        line: ep.line, ch: ep.character,
                        end_line: ep.line, end_ch: ep.character + len(nm),
                        detail: "", doc: "", depth: depth + 1,
                        scope_start: body_brace ? -1 : pos_key(ep.line, ep.character),
                        scope_end: end_k, order: i + 1
                    };
                    decls += one;
                    if body_brace { pending_params += one }
                    i = i + 2;
                } else { i = i + 1; }
            } else if (s.kind == scan.K_contextual && (w == "type" || w == "enum")) {
                let dd = decl_after(sps, src, i, path, D_TYPE, depth, opens, d);
                if is_some(dd) {
                    let one = dd !;
                    one.doc = doc_above(src, s.line - 1, d);
                    decls += one;
                    let lt = scope_next_code(sps, i + 1);
                    if lt < len(sps) && sps[lt].kind == scan.K_operator && src[sps[lt].off:sps[lt].end] == "<" {
                        let end_k = scope_decl_end_key(sps, src, lt, d);
                        let _ = scope_add_tparams(sps, src, lt, path, depth, d, decls, pending_tparams, end_k);
                    }
                    i = i + 2;
                } else { i = i + 1; }
            } else if (w == "import") {
                let imp = scan.scan_import(src, sps, i);
                if (imp.spec.error == "") {
                    foreach (item in imp.spec.items) {
                        let a = pos.doc_to_lsp(d, s.line, s.col + item.col - 1);
                        let kind = if (item.member == "") { D_IMPORT } else { D_SELECTED };
                        imports[item.local] = imp.spec;
                        decls += { name: item.local, kind: kind, file: path, line: a.line, ch: a.character,
                            end_line: a.line, end_ch: a.character + len(item.local), detail: imp.spec.path,
                            doc: "", depth: depth, scope_start: -1, scope_end: -1, order: i };
                    };
                };
                i = imp.next;
            } else if (w == "fn") {
                i = i + 1;
            } else {
                if (s.kind == scan.K_ident && maybe_param(sps, src, i) && in_params(sps, src, i)) {
                    let p = pos.doc_to_lsp(d, s.line, s.col);
                    let one: IdxDecl = {
                        name: src[s.off:s.end], kind: D_PARAM, file: path,
                        line: p.line, ch: p.character,
                        end_line: p.line, end_ch: p.character + len(src[s.off:s.end]),
                        detail: param_detail(sps, src, i), doc: "",
                        depth: depth, scope_start: -1, scope_end: -1, order: i
                    };
                    decls += one;
                    pending_params += one;
                }
                i = i + 1;
            }
        }
    }
    let ends = scope_end_map(closed);
    let di = 0;
    while (di < len(decls)) {
        let dcl = decls[di];
        if (dcl.scope_start >= 0 && dcl.scope_end < 0) {
            let key = tparam_body[dcl.scope_start] ?? dcl.scope_start;
            let got = ends[key];
            let e = -1;
            if is_some(got) { e = got !; };
            dcl.scope_end = e;
            decls[di] = dcl;
        };
        di = di + 1;
    };
    let f: FileIdx = { path: path, decls: decls, imports: imports, opens: opens, closed: closed, scope_ends: ends };
    f
}

// The names `let (a, b) =`, `let { x, y: z } =` or `let some(v) =` binds, from
// the pattern's first span: none for `let a =`.
def pattern_names(sps: [Span], src: str, start: long) -> [long] {
    let out: [long] = [];
    let depth = 0;
    let i = start;
    let word = (n: long) => n < len(sps) ? src[sps[n].off:sps[n].end] : "";
    if i < len(sps) && sps[i].kind == scan.K_ident && word(i + 1) in ["=", ":", ";", ""] { return out }
    while i < len(sps) && i - start < 200 {
        let w = word(i);
        if w in ["(", "[", "{"] { depth++ }
        else if w in [")", "]", "}"] { depth-- }
        else if depth == 0 && w in ["=", ":", ";"] { break }
        else if sps[i].kind == scan.K_ident {
            let next = word(i + 1);
            let c = src[sps[i].off];
            let type_name = i + 1 < len(sps) && sps[i + 1].kind == scan.K_ident || next in ["(", "{", ".", ":"] || word(i - 1) == ".";
            if !type_name && w != "_" && w != "none" && !(c >= 'A' && c <= 'Z') { out += i }
        }
        i++
    }
    out
}

// The names of an enum's cases, from the span of its own name.
def case_names(sps: [Span], src: str, start: long) -> [long] {
    let out: [long] = [];
    let depth = 0;
    let braces = 0;
    for i in start + 1..len(sps) {
        if sps[i].kind == scan.K_punct {
            let c = src[sps[i].off];
            if c == '{' { braces++ }
            if c == '(' || c == '[' || c == '{' { depth++ }
            else if c == ')' || c == ']' || c == '}' {
                depth--;
                if c == '}' { braces-- }
                if depth == 0 && c == '}' { break }
            }
        }
        else if braces == 1 && depth == 1 && sps[i].kind == scan.K_ident && (is_char(sps[i - 1], src, '{') || is_char(sps[i - 1], src, CH_COMMA)) { out += i }
    }
    out
}

def scan_word(src: str, s: Span) -> str {
    let out = "";
    if (s.kind == scan.K_ident || s.kind == scan.K_keyword || s.kind == scan.K_contextual) {
        out = src[s.off:s.end];
    }
    out
}

def pos_key(line: long, col: long) -> long { line * 1000000 + col }

// The declaration introduced by the keyword at span index `i`, if the next span
// is a name.
def decl_after(sps: [Span], src: str, i: long, path: str, kind: long, depth: long, opens: [long], d: SrcDoc) -> IdxDecl? {
    let out: IdxDecl? = none;
    let ni = i + 1;
    if (ni < len(sps) && (sps[ni].kind == scan.K_ident || (kind == D_DEF || kind == D_METHOD) && operator_span(sps, src, ni))) {
        let nm = src[sps[ni].off:sps[ni].end];
        let a = pos.doc_to_lsp(d, sps[ni].line, sps[ni].col);
        let scope = -1;
        if (len(opens) > 0) { scope = opens[len(opens) - 1]; }
        let det = "";
        if (kind == D_DEF || kind == D_METHOD || kind == D_PROPERTY) { det = header_text(sps, src, ni); }
        else if (kind == D_LET || kind == D_CONST) { det = annotation_text(sps, src, ni); }
        let one: IdxDecl = {
            name: nm, kind: kind, file: path,
            line: a.line, ch: a.character,
            end_line: a.line, end_ch: a.character + len(nm),
            detail: det, doc: "",
            depth: depth, scope_start: scope, scope_end: -1, order: ni
        };
        out = some(one);
    }
    out
}

// A `def`'s header as written: "(x: long) -> long".
def header_text(sps: [Span], src: str, name_i: long) -> str {
    let open_i = -1;
    let j = name_i + 1;
    let go = true;
    while (go && j < len(sps) && open_i < 0 && j - name_i < 60) {
        let s = sps[j];
        if (s.kind == scan.K_punct && src[s.off:s.end] == "(") { open_i = j; go = false; }
        else if (s.kind == scan.K_punct && src[s.off:s.end] == "{") { go = false; }
        else if (s.line - sps[name_i].line > 4) { go = false; }
        else { j = j + 1; }
    }
    if (open_i < 0) { return ""; }
    let close_i = open_i;
    let depth2 = 0;
    let k = open_i;
    let paren = true;
    while (paren && k < len(sps)) {
        let s = sps[k];
        // `k` advances on EVERY branch. Leaving it off the `(` one made this
        // an infinite loop: k starts AT open_i, which is a `(`, so depth2 grew
        // without k ever moving, and the `src[s.off:s.end]` in the test
        // allocated a fresh one-character string every pass until the heap ran
        // out. Any def with a parameter list -- `def f() -> long { 1 }` -- hit
        // it, so `index_src` reported "out of memory" on almost every input.
        if (s.kind == scan.K_punct && src[s.off:s.end] == "(") { depth2 = depth2 + 1; k = k + 1; }
        else if (s.kind == scan.K_punct && src[s.off:s.end] == ")") {
            depth2 = depth2 - 1;
            if (depth2 == 0) { close_i = k; paren = false; } else { k = k + 1; }
        } else { k = k + 1; }
    }
    let out = src[sps[open_i].off:sps[close_i].end];
    // any written promises (`noalloc`, ...), and the return type, if one was written
    let promises = "";
    let r = close_i + 1;
    let found_arrow = false;
    while (r < len(sps) && r < close_i + 12) {
        let s = sps[r];
        if (s.kind == scan.K_punct && (src[s.off:s.end] == "{" || src[s.off:s.end] == ";")) {
            break;
        } else if (s.kind == scan.K_operator && src[s.off:s.end] == "->") {
            found_arrow = true;
            break;
        } else {
            let pw = src[s.off:s.end];
            if (scan.is_promise(pw)) { promises += " " + pw; };
            r = r + 1;
        }
    }
    out += promises;
    if (found_arrow) {
        // The return type runs from just after the `->` to the `{` or the `;`
        // that ends the header. Collected as a span range and tested with
        // `last > first`, which means "at least one span was taken".
        //
        // The test used to be `last > r + 2`, which is off by one and dropped the
        // return type whenever it was a SINGLE word -- `def f() -> long {` --
        // which is most defs. The type was there the whole time, at `r + 1`; the
        // comparison just never admitted it. So every hover in this server showed
        // a signature with no return type, and it read as though the language had
        // none.
        let first = r + 1;
        let last = first;
        while (last < len(sps)) {
            let t = sps[last];
            if (t.kind == scan.K_punct && (src[t.off:t.end] == "{" || src[t.off:t.end] == ";")) { break; }
            last = last + 1;
        }
        if (last > first) {
            out += " -> " + trim_both(src[sps[first].off:sps[last - 1].end]);
        }
    }
    out
}

// A binding's annotation as written: ": long". Empty when there is none, which
// is the honest answer -- a bare `let x = 1` has nothing written to show.
def annotation_text(sps: [Span], src: str, name_i: long) -> str {
    colon_tail(sps, src, name_i, "=", 2)
}

// A parameter's own annotation: ": long" after the name.
def param_detail(sps: [Span], src: str, i: long) -> str {
    colon_tail(sps, src, i, ",", 3)
}

// The text from a `:` after the name at span index `name_i` up to `stopper` (a
// punctuation token) or `max_lines` lines, whichever comes first. Shared by a
// binding's annotation and a parameter's, which differ only in what ends them.
def colon_tail(sps: [Span], src: str, name_i: long, stopper: str, max_lines: long) -> str {
    let out = "";
    let j = name_i + 1;
    let has_colon = false;
    if (j < len(sps) && sps[j].kind == scan.K_punct && src[sps[j].off:sps[j].end] == ":") { has_colon = true; }
    if (has_colon) {
        let last = j + 1;
        let go = true;
        while (go && last < len(sps)) {
            let t = sps[last];
            if (t.kind == scan.K_punct) {
                let c = src[t.off:t.end];
                if (c == stopper || c == ")" || c == ";" || c == "{" || c == "=") { go = false; }
                else { last = last + 1; }
            } else if (t.line - sps[name_i].line > max_lines) { go = false; }
            else { last = last + 1; }
        }
        if (last > j + 1) { out = trim_both(src[sps[j].off:sps[last - 1].end]); }
    }
    out
}

// Whether the identifier at span index `i` sits inside a parameter list.
//
// Backward scan: the nearest enclosing bracket must be `(` and it must be part of
// a header -- no `;` and no `}` between them. A `(` in a call is preceded by an
// identifier, so "no identifier between the `(` and here" separates the two.
// Is the `(` at span index k the parameter list of a `def`?
//
// The test that was here first -- "the token after the `(` is an identifier" --
// is true of every call in the program: walking back from an argument reaches
// the call's own `(`, and the argument is an identifier right after it. So
// `println(shared)` indexed `shared` as a PARAMETER of the enclosing def, and a
// jump on it landed on the use instead of on `let shared` a line away.
//
// What tells a parameter list apart is what comes BEFORE the `(`: `def`, then
// the def's name. Comments may sit between them (scan_full keeps comments as
// spans), so they are stepped over.
def def_params_at(sps: [Span], src: str, k: long) -> bool {
    let j = scope_prev_code(sps, k);
    if (j >= 0 && sps[j].kind == scan.K_keyword && src[sps[j].off:sps[j].end] == "def") {
        return true;
    };
    // Generic function or method: `def foo<T>(...)` / `def new Box<T>(...)`
    if (j >= 0 && sps[j].kind == scan.K_operator && src[sps[j].end - 1] == '>') {
        j = scope_skip_angles_back(sps, src, j);
        while (j >= 0 && (sps[j].kind == scan.K_comment || sps[j].kind == scan.K_doc)) { j = j - 1; };
    };
    // the def's name
    if (j >= 0 && (sps[j].kind == scan.K_ident || operator_span(sps, src, j))) {
        j = scope_prev_code(sps, j);
        if j >= 0 && sps[j].kind == scan.K_contextual && src[sps[j].off:sps[j].end] in ["get", "set"] {
            j = scope_prev_code(sps, j)
        }
        if (j >= 0 && is_char(sps[j], src, CH_RP)) {
            let pd = 1;
            let p = j - 1;
            while (p >= 0 && pd > 0) {
                if (is_char(sps[p], src, CH_RP)) { pd = pd + 1; }
                else if (is_char(sps[p], src, CH_LP)) { pd = pd - 1; }
                p = p - 1;
            };
            if (pd == 0) {
                let before = scope_prev_code(sps, p + 1);
                return before >= 0 && sps[before].kind == scan.K_keyword && src[sps[before].off:sps[before].end] == "def";
            };
            return false;
        };
        if (j >= 0 && sps[j].kind == scan.K_contextual && src[sps[j].off:sps[j].end] == "new") {
            j = scope_prev_code(sps, j);
        };
        if (j >= 0 && sps[j].kind == scan.K_keyword) {
            let w = src[sps[j].off:sps[j].end];
            if (w == "def" || w == "ndef" || w == "fn") { return true; };
        };
    };
    false
}

def in_params(sps: [Span], src: str, i: long) -> bool {
    let out = false;
    let level = 0;
    let k = i - 1;
    let steps = 0;
    while (k >= 0 && steps < 80) {
        let s = sps[k];
        if (is_char(s, src, CH_RP) || is_char(s, src, CH_RB) || is_char(s, src, CH_RC)) {
            level = level + 1;
        } else if (is_char(s, src, CH_LP)) {
            if (level == 0) {
                out = def_params_at(sps, src, k);
                k = -1;
            } else { level = level - 1; }
        } else if (is_char(s, src, CH_SEMI)) {
            k = -1;
        } else if (is_char(s, src, CH_LB) || is_char(s, src, CH_LC)) {
            if (level == 0) { k = -1; } else { level = level - 1; }
        };
        k = k - 1;
        steps = steps + 1;
    }
    out
}

export {
    D_DEF, D_LET, D_CONST, D_PARAM, D_TYPE, D_IMPORT, D_SELF, D_SELECTED, D_METHOD, D_TPARAM, D_PROPERTY,
    method_name_span, scope_accessor, operator_span, pattern_names, case_names, value_fields,
    IdxDecl, FileIdx, index_src, index_spans, doc_above, trim_both, is_nameish,
    header_text, annotation_text, param_detail, colon_tail, scope_end, scope_end_map,
    in_params, scan_word, pos_key, scope_prev_code
};
