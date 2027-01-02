// Span adapter over the compiler lexer, retaining comments and lexical errors.
import lexer from "../lexer.y";
import decl_scan from "../decl_scan.y";
import imscope from "../import_scope.y";

// ── span kinds ──────────────────────────────────────────────────────────
// Numeric so the formatter and outline can compare kinds without string
// comparisons. These are syntactic classes only.
const K_comment = 1;      // // and /* */ both
const K_string = 2;       // "..."
const K_bstring = 3;      // b"..." b'...'
const K_char = 4;         // 'x'
const K_fstring = 5;      // f"...{expr}..."
const K_number = 6;       // 12, 1.5, 1e10, 0x1f, 0b1010, 0o755, 12n, 129b
const K_ident = 7;        // anything not in the keyword list
const K_keyword = 8;      // reserved words
const K_contextual = 9;   // match, type, spawn, ...: words, not keywords
const K_operator = 10;
const K_punct = 11;       // ( ) { } [ ] , ; :
const K_error = 12;       // a literal that is not closed, or a stray byte
const K_doc = 13;         // /** ... */ -- a doc comment (docs/src/02-lexical.tex)
const K_none = 0;         // whitespace and comments-of-no-account: not a span

type Span = { off: long, end: long, kind: long, line: long, col: long };

// Keep the compiler's import grammar and the editor's bound names identical.
// `item.col` is relative to the import keyword, not the start of this line.
def scan_import(src: str, spans: [Span], i: long) -> { spec: ImportSpec, next: long } {
    let j = i + 1;
    while (j < len(spans) && spans[j].line == spans[i].line) { j++; };
    { spec: import_parse(src[spans[i].off:spans[j - 1].end]), next: j }
};

// The lexer appends one of these to every token stream, and never a span.
def sp(off: long, end: long, kind: long, line: long, col: long) -> Span {
    { off: off, end: end, kind: kind, line: line, col: col }
}

def is_keyword(w: str) -> bool { lexer.lex_reserved(w) }
def is_contextual(w: str) -> bool { lexer.lex_contextual(w) }
def is_promise(w: str) -> bool { lexer.lex_promise(w) }

// The span kind of one lexer token; K_none for one with no span (eof).
def kind_of(src: str, tk: Tok) -> long {
    let t = tk.t;
    let k = K_none;
    if (t == K.comment) { k = K_comment; }
    if (t == K.doc) { k = K_doc; }
    if (t == K.str) { k = K_string; }
    if (t == K.fstr) { k = K_fstring; }
    if (t == K.bstr) { k = K_bstring; }
    if (t == K.char) {
        // `'a'` is a char; `129b` is the SAME token type in the lexer (both
        // build the byte node) and is a number to every reader
        if (tk.off < len(src) && byte_at(src, tk.off) == '\'') { k = K_char; } else { k = K_number; }
    }
    if (t == K.num || t == K.bigint) { k = K_number; }
    if (t == K.id) { if (is_contextual(tk.v)) { k = K_contextual; } else { k = K_ident; } }
    if (t == K.kw) { k = K_keyword; }
    if (t == K.op) { k = K_operator; }
    if (t == K.punct) { k = K_punct; }
    if (t == K.ferr || t == K.stray) { k = K_error; }
    // The ordinary lexer runs after meta expansion; editor spans see the source.
    if (t == K.stray && tk.v == "#") {
        if ((tk.end < len(src) && src[tk.end] == '{') ||
            (tk.off > 0 && src[tk.off - 1] == '}')) { k = K_operator; };
    };
    k
}

// `as` and `to` are operators only between an expression and a type.
// Keep bindings, member names and ordinary uses visible to navigation.
def conversion_word(src: str, spans: [Span], toks: [Tok], i: long) -> bool {
    let j = len(spans) - 1;
    while (j >= 0 && (spans[j].kind == K_comment || spans[j].kind == K_doc)) { j--; };
    if (j < 0) { return false; };
    let prev = spans[j];
    let k = prev.kind;
    if (k == K_punct || k == K_keyword || k == K_operator || k == K_contextual) {
        let word = src[prev.off:prev.end];
        if (k == K_contextual) {
            if (word == "type" || word == "match" || word == "as" || word == "to" || word == "is") { return false; };
        } else if (!(word in [")", "]", "}", "true", "false", "!", "++", "--"])) { return false; };
    };
    let next = i + 1;
    while (next < len(toks) && (toks[next].t == K.comment || toks[next].t == K.doc)) { next++; };
    if (next >= len(toks)) { return false; };
    let t = toks[next];
    t.t == K.id || (t.t == K.op && t.v == "*") || (t.t == K.punct && (t.v == "(" || t.v == "[" || t.v == "{"))
}

// Scanning keeps an f-string or a quote as one span, for formatting and scope
// indexing. This adds the spans of the expressions inside, after its own. The
// lexer separates format specs, doubled braces and a quote's own code.
def field_spans(text: str, spans: [Span]) -> [Span] {
    let out: [Span] = [];
    let start = 0;
    for i in 0..len(spans) {
        let s = spans[i];
        if s.kind != K_fstring { continue }
        out += spans[start:i + 1];
        start = i + 1;
        let quote = text[s.off] == '$';
        let fields = quote ? lexer.quote_walk(text, s.off).fields : lexer.fstr_walk(text, s.off + 1).fields;
        let line = s.line;
        let col = s.col;
        let at = s.off;
        let j = 0;
        while j < len(fields) {
            let lo = fields[j];
            while at < lo {
                if text[at] == '\n' { line++; col = 1 } else { col++ }
                at++
            }
            let expr = text[lo:fields[j + 1]];
            for token in self(expr, scan(expr)) {
                out += { ...token, off: lo + token.off, end: lo + token.end,
                    line: line + token.line - 1, col: token.line == 1 ? col + token.col - 1 : token.col }
            }
            j += quote ? 3 : 4
        }
    }
    if start == 0 { return spans }
    out += spans[start:];
    out
}

def scan_prev_code(toks: [Tok], i: long) -> long {
    let p = i - 1;
    while p >= 0 && (toks[p].t == K.comment || toks[p].t == K.doc) { p-- }
    p
}

def scan_next_code(toks: [Tok], i: long) -> long {
    let n = i + 1;
    while n < len(toks) && (toks[n].t == K.comment || toks[n].t == K.doc) { n++ }
    n
}

def scan_at_stmt_start(toks: [Tok], i: long, p: long) -> bool {
    if p < 0 { return true }
    let prev = toks[p];
    if prev.line < toks[i].line { return true }
    prev.t == K.punct && (prev.v == ";" || prev.v == "{" || prev.v == "}")
}

def scan_line_has_import(toks: [Tok], i: long) -> bool {
    let line = toks[i].line;
    let p = i - 1;
    while p >= 0 && toks[p].line == line {
        if toks[p].t == K.id && toks[p].v == "import" { return true }
        p--
    }
    false
}

def scan_contextual_ok(src: str, spans: [Span], toks: [Tok], i: long) -> bool {
    let tk = toks[i];
    let w = tk.v;
    let p = scan_prev_code(toks, i);
    let n = scan_next_code(toks, i);
    if p >= 0 && toks[p].t == K.op && (toks[p].v == "." || toks[p].v == "?.") { return false }
    if p >= 0 && ((toks[p].t == K.kw && (toks[p].v == "let" || toks[p].v == "const" || toks[p].v == "ndef")) ||
        (toks[p].t == K.id && toks[p].v == "enum")) { return false }
    if p >= 0 && toks[p].t == K.kw && toks[p].v == "def" && w != "new" { return false }
    if p >= 0 && toks[p].t == K.punct && (toks[p].v == "{" || toks[p].v == "(" || toks[p].v == ",") &&
        n < len(toks) && toks[n].t == K.punct && toks[n].v == ":" { return false }
    if is_promise(w) {
        let j = i + 1;
        while j < len(toks) && (toks[j].t == K.comment || toks[j].t == K.doc || (toks[j].t == K.id && is_promise(toks[j].v))) { j++ }
        let header = p >= 0 && (toks[p].v == ")" || is_promise(toks[p].v));
        return j < len(toks) && (toks[j].v == "->" || (header && toks[j].v == "{"))
    }
    if w == "convert" { return decl_scan.scan_conversion_eq(toks, i) >= 0 }
    if w == "as" || w == "to" || w == "is" { return conversion_word(src, spans, toks, i) }
    if w == "test" {
        if !scan_at_stmt_start(toks, i, p) || n >= len(toks) { return false }
        if toks[n].t == K.punct && toks[n].v == "{" { return true }
        if toks[n].t == K.id {
            let n2 = scan_next_code(toks, n);
            return n2 < len(toks) && toks[n2].t == K.punct && toks[n2].v == "{"
        }
        return false
    }
    if w == "assert" || w == "fail" {
        let start_ok = scan_at_stmt_start(toks, i, p) ||
            (p >= 0 && ((toks[p].t == K.op && toks[p].v == "=>") || (toks[p].t == K.kw && toks[p].v == "else")));
        return start_ok && decl_scan.scan_contextual_value(toks, i, w)
    }
    if w == "extends" {
        return p >= 0 && toks[p].t == K.punct && toks[p].v == "}" && n < len(toks) && toks[n].t == K.id
    }
    if w == "get" || w == "set" {
        if p >= 0 && toks[p].v == ")" && n < len(toks) && toks[n].t == K.id {
            let next = scan_next_code(toks, n);
            if next < len(toks) && toks[next].v == "(" { return true }
        }
        if w == "get" { return false }
    }
    if w == "set" {
        return n < len(toks) && toks[n].t == K.punct && toks[n].v == "{" &&
            toks[n].line == tk.line && toks[n].col == tk.col + 3
    }
    if w == "json" {
        return n < len(toks) && toks[n].t == K.punct && (toks[n].v == "{" || toks[n].v == "[") &&
            toks[n].line == tk.line && toks[n].col == tk.col + 4
    }
    if w == "value" {
        if p < 0 || n >= len(toks) || toks[n].t != K.punct || toks[n].v != "{" { return false }
        // `if let some(n) = value { ... }` ends an expression, not a type.
        if toks[p].v == "=" {
            let name = scan_prev_code(toks, p);
            if name < 0 { return false }
            if toks[name].t == K.op && toks[name].v.ends_with(">") { return true }
            let kw = scan_prev_code(toks, name);
            return kw >= 0 && toks[kw].v == "type"
        }
        return toks[p].v in [":", "->", "[", "<", ",", "(", "|", "readonly"]
    }
    if w == "region" || w == "heap" || w == "packed" {
        return n < len(toks) && toks[n].t == K.punct && toks[n].v == "{"
    }
    if w == "bits" {
        if n >= len(toks) || toks[n].t != K.id || !(toks[n].v in ["u8", "u16", "u32", "u64"]) { return false }
        let n2 = scan_next_code(toks, n);
        return n2 < len(toks) && toks[n2].t == K.punct && toks[n2].v == "{"
    }
    if w == "from" { return scan_line_has_import(toks, i) }
    if w == "distinct" { return n < len(toks) && toks[n].t == K.id && toks[n].v == "type" }
    if w == "enum" {
        if n >= len(toks) || toks[n].t != K.id { return false }
        let n2 = scan_next_code(toks, n);
        return n2 < len(toks) && toks[n2].t == K.punct && (toks[n2].v == "{" || toks[n2].v == "(")
    }
    if w == "cabi" { return n < len(toks) && toks[n].t == K.str }
    if w == "embed" { return n < len(toks) && (toks[n].t == K.str || (toks[n].t == K.punct && toks[n].v == "(")) }
    if w == "new" {
        if p >= 0 && toks[p].t == K.kw && toks[p].v == "def" && n < len(toks) && toks[n].t == K.id { return true }
        if n >= len(toks) || toks[n].t != K.id { return false }
        let n2 = scan_next_code(toks, n);
        return n2 < len(toks) && ((toks[n2].t == K.punct && toks[n2].v == "(") ||
            (toks[n2].t == K.op && (toks[n2].v == "<" || toks[n2].v == ".")))
    }
    if w == "catch" {
        if n >= len(toks) { return false }
        if toks[n].t == K.punct && toks[n].v == "{" { return true }
        if toks[n].t == K.id {
            let n2 = scan_next_code(toks, n);
            return n2 < len(toks) && toks[n2].t == K.op && toks[n2].v == "=>"
        }
        return false
    }
    if w == "type" {
        let start_ok = scan_at_stmt_start(toks, i, p) || (p >= 0 && toks[p].t == K.id && toks[p].v == "distinct");
        return start_ok && n < len(toks) && toks[n].t == K.id
    }
    if w == "import" || w == "export" { return scan_at_stmt_start(toks, i, p) }
    if w == "readonly" {
        return n < len(toks) && (toks[n].t == K.id ||
            (toks[n].t == K.punct && (toks[n].v == "[" || toks[n].v == "{")) ||
            (toks[n].t == K.op && toks[n].v == "*"))
    }
    if w == "match" || w == "lock" {
        return n < len(toks) &&
            !(toks[n].t == K.punct && (toks[n].v == ";" || toks[n].v == "," || toks[n].v == ")" || toks[n].v == "]" || toks[n].v == "}")) &&
            !(toks[n].t == K.op && (toks[n].v == "=" || toks[n].v == "."))
    }
    true
}

def scan_full(src: str) -> { spans: [Span], bad: [Span] } {
    let toks = lexer.tokenize_lsp(src);
    let spans: [Span] = [];
    let bad: [Span] = [];
    let i = 0;
    while (i < len(toks)) {
        let tk = toks[i];
        let k = kind_of(src, tk);
        if k == K_contextual && !scan_contextual_ok(src, spans, toks, i) {
            k = K_ident
        }
        if (k != K_none) {
            let one = sp(tk.off, tk.end, k, tk.line, tk.col);
            spans += one;
            if (k == K_error) { bad += one; };
        };
        i = i + 1;
    };
    { spans: spans, bad: bad }
}

def scan(src: str) -> [Span] {
    scan_full(src).spans
}

// A semicolon outside a string or comment is a lexer restart point.
// Reuse all spans up to it. Scan through EOF since an edit can change
// where a multiline literal closes or how a contextual word is classified.
def common_prefix(old: str, text: str) -> long {
    let common = 0;
    while common < len(old) && common < len(text) && old[common] == text[common] { common++ }
    common
}

def rescan(old: str, spans: [Span], text: str) -> [Span] {
    let common = common_prefix(old, text);
    let keep = 0;
    for i in 0..len(spans) {
        let s = spans[i];
        if s.end > common { break }
        if s.kind == K_punct && old[s.off] == ';' { keep = i + 1 }
    }
    if keep == 0 { return scan(text) }
    let last = spans[keep - 1];
    let out = spans[:keep];
    for s in scan(text[last.end:]) {
        out += sp(s.off + last.end, s.end + last.end, s.kind,
            s.line + last.line - 1, if s.line == 1 { s.col + last.col } else { s.col })
    }
    out
}

// A name for a kind, for a diagnostic or a test.
def kind_name(k: long) -> str {
    let n = "?";
    if (k == K_comment) { n = "comment"; }
    if (k == K_doc) { n = "doc"; }
    if (k == K_string) { n = "string"; }
    if (k == K_bstring) { n = "bstring"; }
    if (k == K_char) { n = "char"; }
    if (k == K_fstring) { n = "fstring"; }
    if (k == K_number) { n = "number"; }
    if (k == K_ident) { n = "ident"; }
    if (k == K_keyword) { n = "keyword"; }
    if (k == K_contextual) { n = "contextual"; }
    if (k == K_operator) { n = "operator"; }
    if (k == K_punct) { n = "punct"; }
    if (k == K_error) { n = "error"; }
    n
}

// ── positions ───────────────────────────────────────────────────────────
//
// The compiler's positions are 1-based with the column counted in BYTES, and
// Tok carries no byte offset at all (lexer.y's `type Tok` is {t, v, line,
// col}). That is not a blocker: the splicer keeps whole lines, so the column is
// already a byte offset within the line, and one table of line-start offsets
// converts in both directions. This is why nothing in lexer.y has to change.

// Byte offset of the start of each 1-based line: out[0] is line 1, out[1] is
// line 2, and so on. One entry per line, including the last even when the text
// does not end in a newline.
def line_starts(src: str) -> [long] {
    let out: [long] = [];
    out += 0;
    let i = 0;
    let n = len(src);
    while (i < n) {
        if (byte_at(src, i) == '\n') { out += i + 1; }
        i = i + 1;
    }
    out
}

// Byte offset of a 1-based (line, byte-column), or -1 if the line is past the
// end.
def off_at(src: str, line: long, col: long) -> long {
    let starts = line_starts(src);
    if (line < 1 || line > len(starts)) { return -1; }
    starts[line - 1] + (col - 1)
}

// ── tolerance ───────────────────────────────────────────────────────────
//
// The server runs `repair` before handing the text to the compiler.
// The lexer calls exit(1) on an unterminated string or block comment, which in
// a server is fatal; instead we report the span as a diagnostic and return a
// buffer with the literal closed, so the rest of the document still checks.
// The editor's own buffer is never modified -- this is a copy.

def repair(src: str) -> { text: str, bad: [Span] } {
    let r = scan_full(src);
    let bad = r.bad;
    let text = src;
    let k = len(bad);
    while (k > 0) {
        k = k - 1;
        let b = bad[k];
        let ch = 0;
        if (b.off < len(src)) { ch = byte_at(src, b.off); }
        if (ch == 47) {
            text = text[0:b.end] + "*/" + text[b.end:];
        } else if (b.kind == K_fstring) {
            text = text[0:b.end] + "\"" + text[b.end:];
        } else if (ch == 34 || ch == 39) {
            text = text[0:b.end] + chr(ch) + text[b.end:];
        } else if (ch == 40) {
            text = text[0:b.end] + ")" + text[b.end:];
        }
    }
    { text: text, bad: bad }
}

export { Span, K_none, K_comment, K_doc, K_string, K_bstring, K_char, K_fstring, K_number, K_ident, K_keyword,
    K_contextual, K_operator, K_punct, K_error, scan, rescan, common_prefix, scan_full, field_spans, repair, kind_name, line_starts, off_at,
    is_keyword, is_contextual, is_promise, scan_import, sp };
