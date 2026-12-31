// Generic collection and target overlays need declaration boundaries before
// the parser can resolve type arguments. Return the first token NOT in the
// declaration (the optional ';' is the caller's), or -1 for an unclosed group.
import lexer from "./lexer.y";

def scan_next_decl(prev: Tok, t: Tok) -> bool {
    let complete = (prev.t == K.id && !(prev.v in ["as", "to", "extends", "packed", "bits"])) ||
        (prev.t == K.punct && prev.v in [")", "]", "}"]) ||
        (prev.t == K.op && prev.v in ["?", "!", ">", ">>", ">>>", "++", "--"]) ||
        prev.t == K.num || prev.t == K.bigint || prev.t == K.str || prev.t == K.bstr || prev.t == K.char ||
        (prev.t == K.kw && (prev.v == "true" || prev.v == "false"));
    complete && ((t.t == K.kw && t.v != "else" && t.v != "in") ||
        (t.t == K.id && !(t.v in ["as", "to", "extends"])))
}

def scan_decl_end(ts: [Tok], start: long, kind: str, header: bool = false) -> long {
    let fn = kind == "def";
    let alias = kind == "type";
    let binding = kind == "let" || kind == "const";
    let depth = 0;
    let angles = 0;
    let body = false;
    for i in start..len(ts) - 1 {
        let t = ts[i];
        // Non-braced aliases and overlay bindings can end before the next
        // declaration. Nested groups and unfinished types still continue.
        if (i > start && depth == 0 && angles == 0 && t.newline && (alias || binding || kind == "convert")) {
            let prev = ts[i - 1];
            if (scan_next_decl(prev, t)) { return i; };
        };
        if ((fn || alias) && depth == 0 && t.t == K.op) {
            // A record in Box<{ x: T }> is neither a body nor the end of
            // the alias. The lexer can combine closing angles and '='.
            // `def (a: T) < (b: T)` defines an operator.
            if (t.v == "<" && !(ts[i - 1].t == K.punct && ts[i - 1].v == ")") && ts[i - 1].v != "def") { angles++; }
            else if (angles > 0) {
                let j = 0;
                while (j < len(t.v) && t.v[j] == '>') { angles--; j++; };
            };
        };
        if (t.t != K.punct) { continue; };
        if (t.v == ";" && depth == 0) { return i; };
        if (t.v == "(" || t.v == "[" || t.v == "{") {
            if (fn && t.v == "{" && depth == 0 && angles == 0) {
                // The return type can itself contain one or more records.
                let prev = ts[i - 1].v;
                body = !(prev == "->" || prev == "|" || prev == "*" || prev == "packed" || (i >= 2 && ts[i - 2].v == "bits"));
                if (body && header) { return i; };
            };
            depth++;
        } else if (t.v == ")" || t.v == "]" || t.v == "}") {
            depth--;
            if (depth < 0) { return -1; };
            if (depth != 0 || angles != 0 || t.v != "}") { continue; };
            if (body || kind == "export") { return i + 1; };
            let next = ts[i + 1];
            if (alias && next.v != "extends" && !(next.t == K.op && (next.v == "?" || next.v == "|" || next.v == "->"))) {
                return i + 1;
            };
            if (binding) {
                // As in parse_expr, continuations win over a separator,
                // even through comments and across line breaks.
                if (next.t == K.op || (next.t == K.kw && (next.v == "else" || next.v == "in"))) { continue; };
                if (next.t == K.id && (next.v == "as" || next.v == "to")) { continue; };
                if (next.t == K.punct && (next.v == "(" || next.v == "[" || next.v == "{" || next.v == ":")) { continue; };
                return i + 1;
            };
        };
    };
    if (fn || depth != 0) { -1 } else { len(ts) - 1 }
};

// The `=` in `convert S to T = f`, not a call of a function named
// `convert` followed by an ordinary `to`. Also used on editor tokens.
def scan_conversion_eq(ts: [Tok], start: long) -> long {
    let depth = 0;
    let directed = false;
    for i in start + 1..len(ts) {
        let t = ts[i];
        if (t.t == K.punct) {
            if (t.v == ";" && depth == 0) { return -1; };
            if (t.v == "(" || t.v == "[" || t.v == "{") { depth++; }
            else if (t.v == ")" || t.v == "]" || t.v == "}") {
                if (depth == 0) { return -1; };
                depth--;
            };
        } else if (depth == 0) {
            if (t.t == K.id && t.v == "to") { directed = true; };
            if (t.t == K.op && t.v == "=") { return directed ? i : -1; };
        };
    };
    -1
};

// Shared predicate for statement-starting tokens (parser + LSP scanner).
def scan_stmt_starts(t: Tok) -> bool {
    if (t.t == K.kw) { return t.v != "else" && t.v != "in"; };
    if (t.t == K.punct) { return t.v == "{" || t.v == "[" || t.v == "("; };
    if (t.t == K.op) { return t.v in ["-", "!", "~", "&", "*", "++", "--"]; };
    t.t == K.id || t.t == K.num || t.t == K.bigint || t.t == K.str || t.t == K.fstr || t.t == K.bstr || t.t == K.char || t.t == K.ferr
};

// Shared predicate for contextual statement keywords that take a value (`assert`, `fail`).
// Tolerates comment tokens so both compiler and LSP token streams agree.
def scan_contextual_value(toks: [Tok], p: long, word: str) -> bool {
    if p < 0 || p >= len(toks) || toks[p].t != K.id || toks[p].v != word { return false }
    let next = p + 1;
    while next < len(toks) && (toks[next].t == K.comment || toks[next].t == K.doc) { next++ }
    if next >= len(toks) { return false }
    let e = toks[next];
    if e.t == K.eof || e.line != toks[p].line { return false }
    if e.t == K.id { return !(e.v in ["as", "to", "is", "in"]) }
    if e.t == K.kw { return e.v in ["try", "if", "true", "false", "def"] }
    if e.t in [K.str, K.fstr, K.bstr, K.num, K.bigint, K.char, K.ferr] || (e.t == K.punct && e.v == "{") { return true }
    if e.col <= toks[p].col + len(word) { return false }
    if word == "assert" && e.t == K.punct && e.v == "(" { return true }
    if e.t == K.punct && e.v == "[" { return true }
    let after = next + 1;
    while after < len(toks) && (toks[after].t == K.comment || toks[after].t == K.doc) { after++ }
    if after >= len(toks) { return false }
    let prefix = e.v in ["-", "!", "~"] || (word == "assert" && e.v in ["++", "--", "&", "*"]);
    e.t == K.op && prefix && e.line == toks[after].line &&
        toks[after].col == e.col + len(e.v) && scan_stmt_starts(toks[after])
};

export { scan_decl_end, scan_conversion_eq, scan_stmt_starts, scan_contextual_value };
