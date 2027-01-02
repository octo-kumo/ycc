// parser.y — parse a token list into an AST of nested records.
//
// Compiler role: tokens -> syntax only. It does not resolve names or check
// types. A malformed construct becomes an Err node so the parser can keep
// going and report at the offending token.
//
// The reader's route is docs/compiler/README.md; the AST shapes are generated
// from ast_schema.y (and listed in docs/compiler/generated/ast.md).

// For its alias Tok.
import tags from "./tags.y";
import ktgt from "./target.y";
import lexer from "./lexer.y";
import litt from "./literal_type.y";
import decl_scan from "./decl_scan.y";
import langschema from "./language_schema.y";
import tests from "./test_scopes.y";
import cov from "./test_coverage.y";

// ── loop labels ─────────────────────────────────────────
let ploop_names: [str] = [];

def loop_push(nm: str) -> void {
    ploop_names += nm;
};

def loop_pop() -> void {
    ploop_names = ploop_names[0:len(ploop_names) - 1];
};

def loop_resolve(label: str) -> str {
    if (label == "") { return ""; };
    let found = -1;
    let i = len(ploop_names) - 1;
    while (found < 0 && i >= 0) {
        if (ploop_names[i] == label) { found = i; };
        i = i - 1;
    };
    if (found < 0) {
        if (len(ploop_names) > 0) { found = 0; } else { return label; };
    };
    found as str
};

// Node shapes and child operations share one compile-time schema.
import node_schema from "./ast_nodes.y";
import cleanup from "./cleanup.y";

// `init` is an enum field's default, a literal_type.y lit_code.
type Field = { name: str, opt: bool, typ: Type, init?: str };
// Sized integers carry byte width, sign and byte order; packed records use
// bk = 0, while bitmap bk names the backing integer's byte width.
// TRef is the recursive-alias edge. TFree/TPend are checker markers.
import type_nodes from "./type_nodes.y";
import generics from "./generics.y";
type RetNote = { typ: Type, line: long, col: long, value: long? };

// A parse result for expressions, and one for types.
type Parsed = { node: Node, pos: long };
type ParsedArgs = { args: [Node], names: [str], sites: [long], pos: long };
let no_arg_names: [str] = [];
let no_arg_order: [long] = [];
// Where the expression being parsed began when a block follows it (an `if`'s
// condition, a loop's range, a `match` subject), or -1.
let parse_head = -1;
type PType = { node: Type, pos: long };
type PatRes = { test: Node, binds: [Node], wild: bool, pos: long };
// One `?.` waiting for its chain to close (parse_postfix): the temp its
// receiver is bound to, that receiver, and the operator's position.
type PropCtx = { tmp: str, recv: Node, line: long, col: long };

// ── token helpers ────────────────────────────────────────────────────────

// Clamp lookahead to the trailing EOF token, including malformed input.
def tclamp(toks: [Tok], p: long) -> long {
    let n = len(toks);
    let q = p;
    if (q >= n) { q = n - 1; }
    q
};

def tt(toks: [Tok], p: long) -> long {
    // NOTE: bind the token, then read its field. The inline form
    // `toks[p].t` parses fine today (index-then-dot is an ordinary postfix
    // chain — see parse_postfix), but it is a one-read-per-peek either way,
    // so every helper below keeps this shape.
    (toks[tclamp(toks, p)]).t
};
def tv(toks: [Tok], p: long) -> str {
    (toks[tclamp(toks, p)]).v
};
def tline(toks: [Tok], p: long) -> long {
    (toks[tclamp(toks, p)]).line
};
def tcol(toks: [Tok], p: long) -> long {
    (toks[tclamp(toks, p)]).col
};

def is_kw(toks: [Tok], p: long, w: str) -> bool {
    let tok = toks[tclamp(toks, p)];
    if (tok.t == K.kw) {
        if (tok.v == w) { true } else { false }
    } else { false }
};
def is_punct(toks: [Tok], p: long, w: str) -> bool {
    let tok = toks[tclamp(toks, p)];
    if (tok.t == K.punct) {
        if (tok.v == w) { true } else { false }
    } else { false }
};
def is_op(toks: [Tok], p: long, w: str) -> bool {
    let tok = toks[tclamp(toks, p)];
    if (tok.t == K.op) {
        if (tok.v == w) { true } else { false }
    } else { false }
};

def res(node: Node, p: long) -> Parsed {
    { node: node, pos: p }
};

def tres(node: Type, p: long) -> PType {
    { node: node, pos: p }
};

// ── malformed input ──────────────────────────────────────────────────────

// The token at p, for a message: 'x', or end of input.
def tok_desc(toks: [Tok], p: long) -> str {
    if (tt(toks, p) == K.eof) { "end of input" } else { "'" + tv(toks, p) + "'" }
};

// "expected WHAT, got 'x'" at token p.
def expect_err(toks: [Tok], p: long, what: str) -> Err {
    { eid: 0, k: K.err, msg: "expected " + what + ", got " + tok_desc(toks, p), line: tline(toks, p), col: tcol(toks, p) }
};

// `node` followed by `closer` at p: the node, past the closer -- or, when
// something else stands there, an error in the node's place (and nothing
// skipped, so the stray token is seen by whatever parses next).
def close_res(toks: [Tok], p: long, closer: str, node: Node) -> Parsed {
    if (is_punct(toks, p, closer)) {
        res(node, p + 1)
    } else {
        res(expect_err(toks, p, "'" + closer + "'"), p)
    }
};

// Past `closer` at p when it is there (an error was planted otherwise).
def skip_close(toks: [Tok], p: long, closer: str) -> long {
    if (is_punct(toks, p, closer)) { p + 1 } else { p }
};

// A name token (identifiers; keywords too, as record keys and fields).
def is_name_tok(toks: [Tok], p: long) -> bool {
    let t = tt(toks, p);
    t == K.id || t == K.kw
};

// ── operator precedence ──────────────────────────────────────────────────

// The bitwise operators bind tighter than the comparisons (unlike C, where
// `a & m == 0` is `a & (m == 0)`): `|` < `^` < `&` < the shifts < `+ -`.
def op_prec(op: str) -> long {
    if (op == "||") { 1 }
    else if (op == "&&") { 2 }
    else if (op == "==") { 3 }
    else if (op == "!=") { 3 }
    else if (op == "<") { 4 }
    else if (op == ">") { 4 }
    else if (op == "<=") { 4 }
    else if (op == ">=") { 4 }
    else if (op == "in") { 4 }
    else if (op == "::") { 5 }
    else if (op == "|") { 6 }
    else if (op == "^") { 7 }
    else if (op == "&") { 8 }
    else if (op == "<<") { 9 }
    else if (op == ">>") { 9 }
    else if (op == ">>>") { 9 }
    else if (op == "+") { 10 }
    else if (op == "-") { 10 }
    else if (op == "*") { 11 }
    else if (op == "/") { 11 }
    else if (op == "%") { 11 }
    else { 0 }
};

// ── Set and JSON literals ────────────────────────────────────────────────

// `set` and `json` stay ordinary identifiers unless an opener immediately
// follows: `set{`, `json{` or `json[`.
def set_sigil_at(toks: [Tok], p: long) -> bool {
    if (tt(toks, p) != K.id || tv(toks, p) != "set") { false }
    else if (!is_punct(toks, p + 1, "{")) { false }
    else if (tline(toks, p + 1) != tline(toks, p)) { false }
    else { tcol(toks, p + 1) == tcol(toks, p) + 3 }
};

def parse_set_lit(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let pos = p + 2; // skip 'set' and '{'
    let elems: [Node] = [];
    while (pos < len(toks) && !is_punct(toks, pos, "}") && tt(toks, pos) != K.eof) {
        let el = parse_expr(toks, pos);
        elems += el.node;
        pos = el.pos;
        if (is_punct(toks, pos, ",") || is_punct(toks, pos, ";")) { pos = pos + 1; } else { break; };
    };
    pos = skip_close(toks, pos, "}");
    res({ eid: 0, k: K.setlit, elems: elems, line: ln, col: cl }, pos)
};

def json_sigil_at(toks: [Tok], p: long, opener: str) -> bool {
    if (tt(toks, p) != K.id || tv(toks, p) != "json") { false }
    else if (!is_punct(toks, p + 1, opener)) { false }
    else if (tline(toks, p + 1) != tline(toks, p)) { false }
    else { tcol(toks, p + 1) == tcol(toks, p) + 4 }
};

def json_callee(name: str, ln: long, cl: long) -> Node {
    let obj: Node = { eid: 0, k: K.id, v: "#json", line: ln, col: cl };
    let dot: Dot = { eid: 0, k: K.dot, obj: obj, key: name, line: ln, col: cl, nline: ln, ncol: cl };
    let node: Node = dot;
    node
};

def json_call_name(name: str, args: [Node], ln: long, cl: long) -> Node {
    mk_call(json_callee(name, ln, cl), args, ln, cl)
};

def json_call0(name: str, ln: long, cl: long) -> Node {
    let args: [Node] = [];
    json_call_name(name, args, ln, cl)
};

def json_call1(name: str, arg: Node, ln: long, cl: long) -> Node {
    let args: [Node] = [];
    args += arg;
    json_call_name(name, args, ln, cl)
};

def json_err(msg: str, ln: long, cl: long) -> Node {
    let e: Node = { eid: 0, k: K.err, msg: msg, line: ln, col: cl };
    e
};

def parse_json_value(toks: [Tok], p: long) -> Parsed {
    let t = tt(toks, p);
    let v = tv(toks, p);
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if (t == K.str) {
        res(json_call1("str", { eid: 0, k: K.str, v: v, line: ln, col: cl }, ln, cl), p + 1)
    } else if (t == K.num) {
        res(json_call1("numtext", { eid: 0, k: K.str, v: v, line: ln, col: cl }, ln, cl), p + 1)
    } else if (is_op(toks, p, "-") && tt(toks, p + 1) == K.num) {
        res(json_call1("numtext", { eid: 0, k: K.str, v: "-" + tv(toks, p + 1), line: ln, col: cl }, ln, cl), p + 2)
    } else if (is_kw(toks, p, "true")) {
        res(json_call1("boolean", { eid: 0, k: K.bool, v: "true", line: ln, col: cl }, ln, cl), p + 1)
    } else if (is_kw(toks, p, "false")) {
        res(json_call1("boolean", { eid: 0, k: K.bool, v: "false", line: ln, col: cl }, ln, cl), p + 1)
    } else if (t == K.id && v == "null") {
        res(json_call0("nul", ln, cl), p + 1)
    } else if (is_punct(toks, p, "{")) {
        let o = parse_json_object(toks, p);
        res(json_call1("object", o.node, ln, cl), o.pos)
    } else if (is_punct(toks, p, "[")) {
        let a = parse_json_array(toks, p);
        res(json_call1("array", a.node, ln, cl), a.pos)
    } else if (json_sigil_at(toks, p, "{") || json_sigil_at(toks, p, "[")) {
        parse_json_primary(toks, p)
    } else if (t == K.id || is_punct(toks, p, "(")) {
        let expr = parse_expr(toks, p);
        res(json_call1("encode", expr.node, ln, cl), expr.pos)
    } else {
        let ce = json_err("expected a JSON value, got " + tok_desc(toks, p), ln, cl);
        if (t == K.eof || is_punct(toks, p, ")") || is_punct(toks, p, "]") || is_punct(toks, p, "}") || is_punct(toks, p, ",") || is_punct(toks, p, ";")) {
            res(ce, p)
        } else {
            res(ce, p + 1)
        }
    }
};

// Build the object members before wrapping them as a JSON value.
def parse_json_object(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let keys: [str] = [];
    let vals: [Node] = [];
    let pos = p + 1;  // skip '{'
    let bad: Node = { eid: 0, k: K.void, line: ln, col: cl };
    while (true) {
        if (is_punct(toks, pos, "}")) {
            pos = pos + 1;
            break;
        } else if (tt(toks, pos) == K.str || tt(toks, pos) == K.id) {
            let key = tv(toks, pos);
            pos = pos + 1;
            if (!is_punct(toks, pos, ":")) {
                bad = json_err("expected ':' after JSON object key", tline(toks, pos), tcol(toks, pos));
                break;
            } else {
                pos = pos + 1;
                let v = parse_json_value(toks, pos);
                keys += key;
                vals += v.node;
                pos = v.pos;
                if (is_punct(toks, pos, ",")) {
                    pos = pos + 1;
                } else if (is_punct(toks, pos, "}")) {
                    pos = pos + 1;
                    break;
                } else {
                    bad = json_err("expected ',' or '}' in JSON object", tline(toks, pos), tcol(toks, pos));
                    break;
                };
            };
        } else {
            // Consume the offending token
            // (unless it is a closer) so the caller can make progress.
            bad = json_err("expected a string key in JSON object, got " + tok_desc(toks, pos), tline(toks, pos), tcol(toks, pos));
            if (!is_punct(toks, pos, "}") && tt(toks, pos) != K.eof) { pos = pos + 1; };
            break;
        };
    };
    if (bad.k == K.err) {
        res(bad, pos)
    } else if (len(keys) == 0) {
        res(json_call0("obj", ln, cl), pos)
    } else {
        res({ eid: 0, k: K.map, keys: keys, vals: vals, line: ln, col: cl }, pos)
    }
};

// `[ ... ]` inside a JSON literal: a bare `[Val]` array (or `json.arr()`
// when empty); the caller wraps it with `json.array`.
def parse_json_array(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let elems: [Node] = [];
    let pos = p + 1;  // skip '['
    let bad: Node = { eid: 0, k: K.void, line: ln, col: cl };
    while (true) {
        if (is_punct(toks, pos, "]")) {
            pos = pos + 1;
            break;
        } else {
            let v = parse_json_value(toks, pos);
            elems += v.node;
            pos = v.pos;
            if (is_punct(toks, pos, ",")) {
                pos = pos + 1;
            } else if (is_punct(toks, pos, "]")) {
                pos = pos + 1;
                break;
            } else {
                bad = json_err("expected ',' or ']' in JSON array", tline(toks, pos), tcol(toks, pos));
                break;
            };
        };
    };
    if (bad.k == K.err) {
        res(bad, pos)
    } else if (len(elems) == 0) {
        res(json_call0("arr", ln, cl), pos)
    } else {
        res({ eid: 0, k: K.array, elems: elems, line: ln, col: cl }, pos)
    }
};

def parse_json_primary(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if (json_sigil_at(toks, p, "{")) {
        let o = parse_json_object(toks, p + 1);
        res(json_call1("object", o.node, ln, cl), o.pos)
    } else if (json_sigil_at(toks, p, "[")) {
        let a = parse_json_array(toks, p + 1);
        res(json_call1("array", a.node, ln, cl), a.pos)
    } else {
        res((json_err("expected '{' or '[' after 'json'", ln, cl)), p)
    }
};

// As for sizeof, a Narrow carries a type through parsing until aliases
// are in scope. A codec is specialized before checking and emission.
def parse_json_codec(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let tp = parse_type_full(toks, p + 4);
    let err = type_err(tp.node);
    if (err.k == K.err) { return res(err, tp.pos); };
    if (!is_op(toks, tp.pos, ">") || !is_punct(toks, tp.pos + 1, "(")) {
        return res(expect_err(toks, tp.pos, "'>(' after the JSON type"), tp.pos);
    };
    let arg = parse_expr(toks, tp.pos + 2);
    let typed: Narrow = { eid: 0, k: K.narrow, e: arg.node, typ: tp.node, line: ln, col: cl };
    let args: [Node] = [];
    args += typed;
    let callee: Node = { eid: 0, k: K.id, v: "#json." + tv(toks, p + 2), line: ln, col: cl };
    close_res(toks, arg.pos, ")", mk_call(callee, args, ln, cl))
};

// ── arrow closures ───────────────────────────────────────────────────────

// Is the parenthesized group at p a parameter list followed by `=>`? The
// scan accepts names, optional `: T` (balanced brackets/parens, no commas
// at the top level), commas and the final `)`. It is deliberately
// conservative: anything else is an ordinary parenthesized expression.
def arrow_params_at(toks: [Tok], p: long) -> bool {
    if (!is_punct(toks, p, "(")) { false }
    else {
        let pos = p + 1;
        let ok = true;
        if (is_punct(toks, pos, ")")) {
            pos = pos + 1;
        } else {
            let go = true;
            while (go) {
                if (tt(toks, pos) != K.id) { ok = false; go = false; }
                else {
                    pos = pos + 1;
                    if (is_punct(toks, pos, ":")) {
                        pos = pos + 1;
                        let depth = 0;
                        while (true) {
                            let tk = tt(toks, pos);
                            if (tk == K.eof) { ok = false; break; }
                            else if (tk == K.punct && (tv(toks, pos) == "(" || tv(toks, pos) == "[" || tv(toks, pos) == "{")) { depth++; pos = pos + 1; }
                            else if (tk == K.punct && (tv(toks, pos) == ")" || tv(toks, pos) == "]" || tv(toks, pos) == "}")) {
                                if (depth == 0) { break; } else { depth--; pos = pos + 1; };
                            }
                            else if (tk == K.punct && tv(toks, pos) == "," && depth == 0) { break; }
                            else { pos = pos + 1; };
                        };
                    };
                };
                if (ok) {
                    if (is_punct(toks, pos, ",")) { pos = pos + 1; }
                    else if (is_punct(toks, pos, ")")) { pos = pos + 1; go = false; }
                    else { ok = false; go = false; };
                };
            };
        };
        if (ok) { is_op(toks, pos, "=>") } else { false }
    }
};

// Parse `(params) => body` or `v => body`; p is at `(` or the lone name.
def parse_arrow_func(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let names: [str] = [];
    let ptypes: [Type] = [];
    let ppos: [long] = [];
    let pos = p;
    if (is_punct(toks, p, "(")) {
        pos = p + 1;
        if (!is_punct(toks, pos, ")")) {
            while (true) {
                if (tt(toks, pos) != K.id) { break; }
                else {
                    names += tv(toks, pos);
                    ppos += tline(toks, pos) * 65536 + tcol(toks, pos);
                    pos = pos + 1;
                    let ty: Type = { k: K.tnone };
                    if (is_punct(toks, pos, ":")) {
                        let tr = parse_type_full(toks, pos + 1);
                        let bad = type_err(tr.node);
                        if (bad.k == K.err) { return res(bad, tr.pos); };
                        ty = tr.node;
                        pos = tr.pos;
                    };
                    ptypes += ty;
                    if (is_punct(toks, pos, ",")) { pos = pos + 1; }
                    else { break; };
                };
            };
        };
        if (is_punct(toks, pos, ")")) { pos = pos + 1; };
    } else {
        names += tv(toks, p);
        ptypes += { k: K.tnone };
        ppos += tline(toks, p) * 65536 + tcol(toks, p);
        pos = p + 1;
    };
    let body = parse_expr(toks, pos + 1);
    let f: Func = { eid: 0, k: K.func, params: names, ptypes: ptypes, ret: { k: K.tnone }, body: block1(body.node, ln, cl), defs: [], label: "", line: ln, col: cl, ppos: ppos, arrow: true, eff: 0 };
    let node: Node = f;
    res(node, body.pos)
};

// ── primary expressions ──────────────────────────────────────────────────

// The hidden name of a tuple element: position i is field "$i". A record
// field name cannot be spelled by a user program ($ is not a word char),
// so a tuple can never collide with a spelled record.
def tuple_key(i: long) -> str {
    "$" + i as str
};

def parse_primary(toks: [Tok], p: long) -> Parsed {
    let t = tt(toks, p);
    let v = tv(toks, p);
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if (t == K.num) {
        res({ eid: 0, k: K.num, v: v, line: ln, col: cl }, p + 1)
    } else if (t == K.bigint) {
        // 1000n -- an arbitrary-precision integer literal.
        res({ eid: 0, k: K.bignum, v: v, line: ln, col: cl }, p + 1)
    } else if (t == K.str) {
        res({ eid: 0, k: K.str, v: v, line: ln, col: cl }, p + 1)
    } else if (t == K.bstr) {
        // b"..." / b'...' -- a [byte] literal
        res({ eid: 0, k: K.bstr, v: v, line: ln, col: cl }, p + 1)
    } else if (t == K.char) {
        // 'a' -- one byte, typed `byte`; v holds its code in decimal
        if (len(v) == 1) {
            res({ eid: 0, k: K.char, v: ord(v) as str, line: ln, col: cl }, p + 1)
        } else {
            res({ eid: 0, k: K.err, msg: "character literal must be exactly one byte, got " + len(v) as str, line: ln, col: cl }, p + 1)
        }
    } else if (t == K.ferr) {
        // a malformed literal (a broken f-string, `0x` without digits):
        // the lexer's message, where it found the fault
        res({ eid: 0, k: K.err, msg: v, line: ln, col: cl }, p + 1)
    } else if (t == K.id) {
        if (is_op(toks, p + 1, ".") && tt(toks, p + 2) == K.id) {
            let end = p + 3;
            if (is_op(toks, end, ".") && tt(toks, end + 1) == K.id) { end += 2; };
            if case_fields(toks, end) {
                let name = parse_type_name(toks, p, false);
                let payload = parse_map(toks, end);
                let variant: Node = { eid: 0, k: K.cast, typ: name.node, e: payload.node, line: ln, col: cl };
                let full = (name.node as TName).name;
                let parent: Type = { k: K.tname, name: full[:last_index_of(full, ".")] };
                return res({ eid: 0, k: K.cast, typ: parent, e: variant, line: ln, col: cl }, payload.pos);
            };
        };
        if (json_sigil_at(toks, p, "{") || json_sigil_at(toks, p, "[")) {
            parse_json_primary(toks, p)
        } else if (set_sigil_at(toks, p)) {
            parse_set_lit(toks, p)
        } else if (v == "new" && ctor_call_start(toks, p)) {
            let rt = parse_type_name(toks, p + 1, false);
            let cname = rt.node.k == K.tname ? (rt.node as TName).name : "";
            let ar = parse_args(toks, rt.pos + 1);
            res({ eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "#new#" + cname, line: ln, col: cl }, args: ar.args, names: ar.names, order: ar.sites, line: ln, col: cl }, skip_close(toks, ar.pos, ")"))
        } else if ((v == "json" || import_advanced) && is_op(toks, p + 1, ".") && tv(toks, p + 2) in ["encode", "decode"] && is_op(toks, p + 3, "<")
            && !import_hidden(ln, v) && import_target(ln, v + ".Val") == "json.Val") {
            parse_json_codec(toks, p)
        } else if (v == "match") {
            parse_match_try(toks, p)
        } else if ((v == "spawn" || v == "fork") && is_punct(toks, p + 1, "{")) {
            // `spawn { ... }`, `fork { ... }`: the builtin on a function of
            // the block (CHOICES_MADE.md 33)
            let b = parse_block(toks, p + 1);
            let args: [Node] = [];
            args += block_func(b.node, ln, cl);
            res({ eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: v, line: ln, col: cl }, args: args, names: no_arg_names, order: no_arg_order, line: ln, col: cl }, b.pos)
        } else if ((v == "lock" || v == "try_lock") && tt(toks, p + 1) == K.id) {
            // `lock m { ... }`: the mutex, then the block
            let outer = parse_head;
            parse_head = p + 1;
            let m = parse_postfix(toks, p + 1);
            parse_head = outer;
            let args: [Node] = [];
            args += m.node;
            if (!is_punct(toks, m.pos, "{")) {
                args += expect_err(toks, m.pos, "'{' (the block " + v + " runs)");
                res({ eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: v, line: ln, col: cl }, args: args, names: no_arg_names, order: no_arg_order, line: ln, col: cl }, m.pos)
            } else {
                let b = parse_block(toks, m.pos);
                args += block_func(b.node, ln, cl);
                res({ eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: v, line: ln, col: cl }, args: args, names: no_arg_names, order: no_arg_order, line: ln, col: cl }, b.pos)
            }
        } else if ((v in ["join", "post", "wait"]) && tt(toks, p + 1) == K.id) {
            // `join t`, `post s`, `wait s`: the builtin on the operand
            let e = parse_postfix(toks, p + 1);
            let args: [Node] = [];
            args += e.node;
            res({ eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: v, line: ln, col: cl }, args: args, names: no_arg_names, order: no_arg_order, line: ln, col: cl }, e.pos)
        } else if (is_op(toks, p + 1, "=>") && !ends_guard(toks, p)) {
            parse_arrow_func(toks, p)
        } else {
            res({ eid: 0, k: K.id, v: v, line: ln, col: cl }, p + 1)
        }
    } else if (is_kw(toks, p, "true")) {
        res({ eid: 0, k: K.bool, v: "true", line: ln, col: cl }, p + 1)
    } else if (is_kw(toks, p, "false")) {
        res({ eid: 0, k: K.bool, v: "false", line: ln, col: cl }, p + 1)
    } else if (is_punct(toks, p, "(")) {
        if (arrow_params_at(toks, p) && !ends_guard(toks, p)) {
            parse_arrow_func(toks, p)
        } else if (is_punct(toks, p + 1, ")")) {
            // `()` is the void value (nothing computed)
            res({ eid: 0, k: K.void, line: ln, col: cl }, p + 2)
        } else {
            let inner = parse_expr(toks, p + 1);
            if (is_punct(toks, inner.pos, ",")) {
                // `(a, b, ...)` is a tuple: a record whose fields are named
                // by position (`$0`, `$1`, ...). The record backend already
                // has the fixed-layout, first-class value this needs; the
                // hidden field names make the type anonymous and structural.
                let keys: [str] = [];
                let vals: [Node] = [];
                keys += tuple_key(0);
                vals += inner.node;
                let pos = inner.pos;
                while (true) {
                    pos = pos + 1;  // skip ','
                    if (is_punct(toks, pos, ")")) {
                        break;
                    } else {
                        let e = parse_expr(toks, pos);
                        keys += tuple_key(len(vals));
                        vals += e.node;
                        pos = e.pos;
                        if (is_punct(toks, pos, ",")) {
                        } else {
                            break;
                        };
                    };
                };
                if (is_punct(toks, pos, ")")) {
                    res({ eid: 0, k: K.rec, keys: keys, vals: vals, line: ln, col: cl }, pos + 1)
                } else {
                    res(expect_err(toks, pos, "',' or ')'"), pos)
                }
            } else {
                close_res(toks, inner.pos, ")", inner.node)
            }
        }
    } else if (is_punct(toks, p, "[")) {
        parse_array(toks, p)
    } else if (is_punct(toks, p, "{")) {
        if (brace_is_map(toks, p)) { parse_map(toks, p) } else { parse_block(toks, p) }
    } else if (is_kw(toks, p, "def")) {
        parse_func(toks, p, false)
    } else if (is_kw(toks, p, "if")) {
        parse_if(toks, p)
    } else if (is_kw(toks, p, "while")) {
        parse_while(toks, p)
    } else if (is_kw(toks, p, "for")) {
        parse_for_or_range(toks, p)
    } else if (is_kw(toks, p, "foreach")) {
        parse_foreach(toks, p)
    } else {
        // Not an expression at all. A closer or separator is left for the
        // construct it belongs to (`f(1 +)` is one error, not two); any
        // other token is consumed, so every caller makes progress.
        let ce = expect_err(toks, p, "an expression");
        if (t == K.eof || is_punct(toks, p, ")") || is_punct(toks, p, "]") || is_punct(toks, p, "}") || is_punct(toks, p, ",") || is_punct(toks, p, ";")) {
            res(ce, p)
        } else {
            res(ce, p + 1)
        }
    }
};

// The types `mutex` and `sem` (types.y t_mutex, t_sem): records whose
// fields no program can name. A mutex's last word is the pid holding it (0
// when free) and a semaphore's the same word of the mutex at 8, so that a
// fork fails fast instead of hanging -- arch_x64.y's y_mutex_lock reads them.
def sync_type(nm: str) -> Type {
    let fs: [Field] = [];
    if (nm == "mutex") {
        fs += { name: "$m", opt: false, typ: { k: K.tlong } };
        fs += { name: "$o", opt: false, typ: { k: K.tlong } };
    } else {
        fs += { name: "$n", opt: false, typ: { k: K.tlong } };
        fs += { name: "$w", opt: false, typ: { k: K.tlong } };
        fs += { name: "$o", opt: false, typ: { k: K.tlong } };
    };
    let t: TRec = { k: K.trec, fields: fs };
    let r: Type = t;
    r
};

// A block as a function of no parameters, its return type inferred.
def block_func(body: Node, ln: long, cl: long) -> Node {
    let f: Func = { eid: 0, k: K.func, params: [], ptypes: [], ret: { k: K.tnone }, body: body, defs: [], label: "", line: ln, col: cl, ppos: [], arrow: false, eff: 0 };
    let node: Node = f;
    node
};

// ── postfix: call, index, slice, dot ─────────────────────────────────────

def parse_postfix(toks: [Tok], p: long) -> Parsed {
    let base = parse_primary(toks, p);
    parse_postfix_tail(toks, base.node, base.pos)
};

def parse_postfix_tail(toks: [Tok], node: Node, pos: long) -> Parsed {
    let go = true;
    // The `?.`s open in this chain, innermost last: each binds its receiver
    // to a temp and wraps the rest of the chain in `if temp is some`. A chain
    // may hold several (`a?.b?.c`), so they stack and unwind LIFO.
    let props: [PropCtx] = [];
    let chain = 0;
    while (go) {
        if (chain > 0 && nest + chain > MAX_NEST) { too_deep("an expression", tline(toks, pos), tcol(toks, pos)); };
        chain++;
        let abi_call = is_id_named(node, "ffi$bind") || is_id_named(node, "ffi$callback");
        if (is_punct(toks, pos, "(") && (abi_call || is_id_named(node, "sizeof") || is_id_named(node, "offsetof") || is_id_named(node, "mmio"))) {
            // Layout and ABI intrinsics: the first argument is a TYPE, kept as
            // a Narrow node (the resolved type travels with it); offsetof's field is
            // a string literal.
            let tp = parse_type_full(toks, pos + 1);
            let te = type_err(tp.node);
            let after = tp.pos;
            if (te.k == K.err) {
                node = te;
                pos = skip_close(toks, after, ")");
            } else {
                let nar: Narrow = { eid: 0, k: K.narrow, e: { eid: 0, k: K.void, line: tline(toks, pos), col: tcol(toks, pos) }, typ: tp.node, line: tline(toks, pos), col: tcol(toks, pos) };
                let targs: [Node] = [];
                targs += nar;
                if (is_id_named(node, "offsetof") && is_punct(toks, after, ",") && is_name_tok(toks, after + 1)) {
                    targs += { eid: 0, k: K.str, v: tv(toks, after + 1), line: tline(toks, after + 1), col: tcol(toks, after + 1) };
                    after = after + 2;
                } else if is_id_named(node, "mmio") || abi_call {
                    while is_punct(toks, after, ",") {
                        let base = parse_expr(toks, after + 1);
                        targs += base.node;
                        after = base.pos;
                        if !abi_call { break }
                    }
                };
                if abi_call && !is_punct(toks, after, ")") {
                    node = expect_err(toks, after, "')' after the FFI arguments")
                } else if is_id_named(node, "mmio") && !is_punct(toks, after, ")") {
                    node = expect_err(toks, after, "')' after the MMIO base")
                } else {
                    node = mk_call(node, targs, tline(toks, pos), tcol(toks, pos));
                }
                pos = skip_close(toks, after, ")");
            };
        } else if (is_punct(toks, pos, "(") && toks[pos].end >= 0 && is_id_named(node, "type")) {
            // type(T): the type, and the type of the description
            let ln = tline(toks, pos);
            let cl = tcol(toks, pos);
            let tp = parse_type_full(toks, pos + 1);
            let te = type_err(tp.node);
            if (te.k == K.err) {
                if (tp.pos == pos + 1) {
                    node = { eid: 0, k: K.err, msg: "type(...) takes a type, e.g. type(Config); use typeof(x) for a value", line: ln, col: cl };
                } else {
                    node = te;
                };
                pos = skip_close(toks, tp.pos, ")");
            } else if (!is_punct(toks, tp.pos, ")")) {
                node = expect_err(toks, tp.pos, "')' after the type");
                pos = skip_close(toks, tp.pos, ")");
            } else {
                let nothing: Node = { eid: 0, k: K.void, line: ln, col: cl };
                let targs: [Node] = [];
                targs += { eid: 0, k: K.narrow, e: nothing, typ: tp.node, line: ln, col: cl };
                targs += { eid: 0, k: K.narrow, e: nothing, typ: { k: K.tname, name: "#reflect.Type" }, line: ln, col: cl };
                node = mk_call({ eid: 0, k: K.id, v: "#type_of", line: (node as Leaf).line, col: (node as Leaf).col }, targs, ln, cl);
                pos = tp.pos + 1;
            };
        } else if (is_punct(toks, pos, "(") && !(toks[pos].end < 0 && (toks[pos].newline || is_punct(toks, pos - 1, "}")))) {
            // (an f-string or a quote on a new line or after a block is no call)
            let a = parse_args(toks, pos + 1);
            if (len(a.names) > 0) {
                node = { eid: 0, k: K.call, callee: node, args: a.args, names: a.names, order: a.sites, line: tline(toks, pos), col: tcol(toks, pos) };
            } else {
                node = mk_call(node, a.args, tline(toks, pos), tcol(toks, pos));
            };
            pos = skip_close(toks, a.pos, ")");
        } else if (is_punct(toks, pos, "[")) {
            // index or slice: arr[i], arr[lo:hi], arr[lo:], arr[:hi], arr[:]
            let bln = tline(toks, pos);
            let bcl = tcol(toks, pos);
            if (is_punct(toks, pos + 1, ":")) {
                if (is_punct(toks, pos + 2, "]")) {
                    // arr[:] — full slice
                    node = { eid: 0, k: K.slice, arr: node, lo: { eid: 0, k: K.void, line: bln, col: bcl }, hi: { eid: 0, k: K.void, line: bln, col: bcl }, line: bln, col: bcl };
                    pos = pos + 3;  // skip '[', ':', ']'
                } else {
                    // arr[:hi] — no lo
                    let second = parse_expr(toks, pos + 2);
                    let c1 = close_res(toks, second.pos, "]", { eid: 0, k: K.slice, arr: node, lo: { eid: 0, k: K.void, line: bln, col: bcl }, hi: second.node, line: bln, col: bcl });
                    node = c1.node;
                    pos = c1.pos;
                };
            } else {
                let first = parse_expr(toks, pos + 1);
                if (is_punct(toks, first.pos, ":")) {
                    if (is_punct(toks, first.pos + 1, "]")) {
                        // arr[lo:] — no hi
                        node = { eid: 0, k: K.slice, arr: node, lo: first.node, hi: { eid: 0, k: K.void, line: bln, col: bcl }, line: bln, col: bcl };
                        pos = first.pos + 2;  // skip ':' and ']'
                    } else {
                        // arr[lo:hi]
                        let second = parse_expr(toks, first.pos + 1);
                        let c2 = close_res(toks, second.pos, "]", { eid: 0, k: K.slice, arr: node, lo: first.node, hi: second.node, line: bln, col: bcl });
                        node = c2.node;
                        pos = c2.pos;
                    };
                } else {
                    // arr[i] — index
                    let c3 = close_res(toks, first.pos, "]", { eid: 0, k: K.index, arr: node, idx: first.node, line: bln, col: bcl });
                    node = c3.node;
                    pos = c3.pos;
                };
            };
            // A broken subscript ends the chain: what follows is unparsed.
            if (node.k == K.err) { go = false; }
        } else if (is_op(toks, pos, ".")) {
            if (is_name_tok(toks, pos + 1)) {
                node = { eid: 0, k: K.dot, obj: node, key: (tv(toks, pos + 1)), line: tline(toks, pos), col: tcol(toks, pos), nline: tline(toks, pos + 1), ncol: tcol(toks, pos + 1) };
                pos = pos + 2;
            } else if (tt(toks, pos + 1) == K.num) {
                // `t.0` / `t.1`: tuple element access. The key is the tuple's
                // hidden positional field name; a non-tuple record simply has
                // no such field and the checker reports it.
                node = { eid: 0, k: K.dot, obj: node, key: (tuple_key(size_lit(tv(toks, pos + 1)))), line: tline(toks, pos), col: tcol(toks, pos), nline: tline(toks, pos + 1), ncol: tcol(toks, pos + 1) };
                pos = pos + 2;
            } else {
                node = expect_err(toks, pos + 1, "a field name after '.'");
                pos = pos + 1;
                go = false;
            };
        } else if (is_op(toks, pos, "!")) {
            // x! -- postfix unwrap, exactly unwrap(x) (traps on none).
            let ua: [Node] = [];
            ua += node;
            node = { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "unwrap", line: tline(toks, pos), col: tcol(toks, pos) }, args: ua, names: no_arg_names, order: no_arg_order, line: tline(toks, pos), col: tcol(toks, pos) };
            pos = pos + 1;
        } else if (is_op(toks, pos, "?.") && (is_name_tok(toks, pos + 1) || is_punct(toks, pos + 1, "["))) {
            let pln = tline(toks, pos);
            let pcl = tcol(toks, pos);
            let tmp = "$p" + pln as str + "_" + pcl as str;
            let ua: [Node] = [];
            // An earlier `?.` in this chain already made everything above it
            // an option, so THIS link's receiver is that option and not the
            // bare sub-chain: `a?.[0]?.w` reads `w` off the element, and
            // `a?.b?.c` off the field whatever the field's own type is.
            let recv = node;
            if (len(props) > 0) {
                let ra: [Node] = [];
                ra += node;
                recv = { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "opt$val", line: pln, col: pcl }, args: ra, names: no_arg_names, order: no_arg_order, line: pln, col: pcl };
            };
            props += { tmp: tmp, recv: recv, line: pln, col: pcl };
            ua += { eid: 0, k: K.id, v: tmp, line: pln, col: pcl };
            node = { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "unwrap", line: pln, col: pcl }, args: ua, names: no_arg_names, order: no_arg_order, line: pln, col: pcl };
            if (is_name_tok(toks, pos + 1)) {
                // The name belongs to the `?.`, not to the loop's own `.`
                // branch: `x?.y` is one operator, like `x[y]`.
                node = { eid: 0, k: K.dot, obj: node, key: tv(toks, pos + 1), line: pln, col: pcl, nline: tline(toks, pos + 1), ncol: tcol(toks, pos + 1) };
                pos = pos + 2;
            } else {
                pos = pos + 1;  // the loop's `[` branch takes the subscript
            };
        } else if (is_op(toks, pos, "?.")) {
            // A `?.` with neither a field name nor `[` after it.
            node = expect_err(toks, pos + 1, "a field name or '[' after '?.'");
            pos = pos + 1;
            go = false;
        } else if (is_op(toks, pos, "++")) {
            // x++ — postfix: the OLD value is the expression's value, and
            // the target is evaluated once (a[f()]++ calls f once).
            node = { eid: 0, k: K.incdec, op: "++", pre: false, tgt: node, line: tline(toks, pos), col: tcol(toks, pos) };
            pos = pos + 1;
            go = false;
        } else if (is_op(toks, pos, "--")) {
            node = { eid: 0, k: K.incdec, op: "--", pre: false, tgt: node, line: tline(toks, pos), col: tcol(toks, pos) };
            pos = pos + 1;
            go = false;
        } else {
            go = false;
        };
    };
    if (len(props) > 0 && node.k != K.err) {
        let pi = len(props) - 1;
        while (pi >= 0) {
            let pc: PropCtx = props[pi];
            let cargs: [Node] = [];
            cargs += { eid: 0, k: K.id, v: pc.tmp, line: pc.line, col: pc.col };
            let test: Node = { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "opt$test", line: pc.line, col: pc.col }, args: cargs, names: no_arg_names, order: no_arg_order, line: pc.line, col: pc.col };
            let vargs: [Node] = [];
            vargs += node;
            let val: Node = { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "opt$val", line: pc.line, col: pc.col }, args: vargs, names: no_arg_names, order: no_arg_order, line: pc.line, col: pc.col };
            let stmts: [Node] = [];
            stmts += let_node(pc.tmp, pc.recv, pc.line, pc.col);
            stmts += { eid: 0, k: K.kw_if, cond: test, then: block1(val, pc.line, pc.col), els: block1({ eid: 0, k: K.id, v: "none", line: pc.line, col: pc.col }, pc.line, pc.col), has_else: true, line: pc.line, col: pc.col };
            node = { eid: 0, k: K.block, stmts: stmts, line: pc.line, col: pc.col };
            pi = pi - 1;
        };
    };
    res(node, pos)
};

def parse_args(toks: [Tok], p: long) -> ParsedArgs {
    let args: [Node] = [];
    let names = no_arg_names;
    let sites = no_arg_order;
    let pos = p;
    while (!is_punct(toks, pos, ")")) {
        let start = pos;
        let labeled = tt(toks, pos) == K.id && is_punct(toks, pos + 1, ":");
        if (labeled) {
            if (len(names) == 0) {
                names = [];
                sites = [];
                for i in 0..len(args) { names += ""; };
            };
            names += tv(toks, pos);
            sites += tline(toks, pos) * 65536 + tcol(toks, pos);
            pos += 2;
        };
        let r = parse_expr(toks, pos);
        pos = r.pos;
        if (!labeled && len(names) > 0) {
            args += { eid: 0, k: K.err, msg: "positional argument after named argument", line: tline(toks, start), col: tcol(toks, start) };
            names += "";
        } else {
            args += r.node;
        };
        if (is_punct(toks, pos, ",")) {
            pos++;
        } else {
            if (!is_punct(toks, pos, ")")) {
                args += { eid: 0, k: K.err, msg: "unexpected " + tok_desc(toks, pos) + " (expected ',' or ')')", line: tline(toks, pos), col: tcol(toks, pos) };
                if (len(names) > 0) { names += ""; };
            };
            break;
        };
    };
    { args: args, names: names, sites: sites, pos: pos }
};

def output_name(name: str) -> bool {
    name == "print" || name == "println" || name == "eprint" || name == "eprintln"
};

// Default f-string fields and multi-argument print use the same conversion
// as `value as str`. Only an explicit format spec needs the #fmt intrinsic.
def mk_call(callee: Node, args: [Node], ln: long, cl: long) -> Node {
    if (is_id_named(callee, "#fmt") && len(args) == 2 && args[1].k == K.str) {
        let spec = args[1] as Leaf;
        if (spec.v == "") { return str_cast(args[0], ln, cl); };
    };
    if (len(args) == 0 && (is_id_named(callee, "println") || is_id_named(callee, "eprintln"))) {
        args = [{ eid: 0, k: K.str, v: "", line: ln, col: cl }];
    };
    if len(args) > 1 && callee.k == K.id && (output_name((callee as Leaf).v) || is_id_named(callee, "#assert.eprintln")) {
        let cat: Node = str_cast(args[0], ln, cl);
        for i in 1..len(args) {
            cat = { eid: 0, k: K.bin, op: "+", l: cat, r: str_cast(args[i], ln, cl), line: ln, col: cl };
        };
        args = [cat];
    };
    { eid: 0, k: K.call, callee: callee, args: args, names: no_arg_names, order: no_arg_order, line: ln, col: cl }
};

def str_cast(arg: Node, ln: long, cl: long) -> Narrow {
    { eid: 0, k: K.cast, e: arg, typ: { k: K.tstr }, line: ln, col: cl }
};

def is_id_named(node: Node, name: str) -> bool {
    if (node.k == K.id) {
        let leaf = node as Leaf;
        leaf.v == name
    } else { false }
};

// ── binary expressions (precedence climbing) ─────────────────────────────

def parse_binary(toks: [Tok], p: long, min_prec: long) -> Parsed {
    let left_r = parse_unary(toks, p);
    let left = left_r.node;
    let pos = left_r.pos;
    // Only here, after the complete signed operand and before any binary
    // operator, are `as` and `to` operators rather than ordinary names.
    while (tt(toks, pos) == K.id && (tv(toks, pos) == "as" || tv(toks, pos) == "to")) {
        // A following `?` or `|` belongs to the expression, not the name.
        let tp = if (tt(toks, pos + 1) == K.id) { parse_type_name(toks, pos + 1, false) }
            else { parse_type_node(toks, pos + 1) };
        let err = type_err(tp.node);
        if (err.k == K.err) { return res(err, tp.pos); };
        let kind = if (tv(toks, pos) == "as") { K.cast } else { K.convert };
        let converted: Narrow = { eid: 0, k: kind, e: left, typ: tp.node, line: tline(toks, pos), col: tcol(toks, pos) };
        let tail = parse_postfix_tail(toks, converted, tp.pos);
        left = tail.node;
        pos = tail.pos;
    };
    let chain = 0;
    while (true) {
        if (chain > 0 && nest + chain > MAX_NEST * 2) { too_deep("an expression", tline(toks, pos), tcol(toks, pos)); };
        chain++;
        let op = tv(toks, pos);
        let prec = 0;
        if (tt(toks, pos) == K.op) { prec = op_prec(op); }
        // `in` is a KEYWORD -- `for x in xs`, `foreach (k in keys(m))` -- and
        // here it is an operator: `"k" in m` asks a map for a key.
        // Both heads find their `in` before parsing an expression
        // that starts after it, so nothing there can see this.
        if (prec == 0 && is_kw(toks, pos, "in")) { prec = op_prec("in"); };
        // `x is T` tests a union's member. `is` is an ordinary name anywhere else.
        let test = prec == 0 && tt(toks, pos) == K.id && op == "is" && tt(toks, pos + 1) == K.id && tline(toks, pos) == tline(toks, pos - 1);
        if test { prec = op_prec("in") }
        if (prec == 0) {
            break;
        } else if (prec < min_prec) {
            break;
        } else if test {
            let r = parse_is(toks, left, pos);
            left = r.node;
            pos = r.pos;
        } else {
            // `::` is right-associative: 1 :: 2 :: [3] is 1 :: (2 :: [3])
            // = [1, 2, 3]. Everything else is left-associative.
            let next_min = prec + 1;
            if (op == "::") {
                next_min = prec;
                nest++;
                if (nest > MAX_NEST * 2) { too_deep("an expression", tline(toks, pos), tcol(toks, pos)); };
                let right_r = parse_binary(toks, pos + 1, next_min);
                nest--;
                left = { eid: 0, k: K.bin, op: op, l: left, r: right_r.node, line: tline(toks, pos), col: tcol(toks, pos) };
                pos = right_r.pos;
            } else {
                let right_r = parse_binary(toks, pos + 1, next_min);
                left = { eid: 0, k: K.bin, op: op, l: left, r: right_r.node, line: tline(toks, pos), col: tcol(toks, pos) };
                pos = right_r.pos;
            };
        };
    };
    res(left, pos)
};

def parse_headed(toks: [Tok], p: long) -> Parsed {
    let outer = parse_head;
    parse_head = p;
    let r = parse_expr(toks, p);
    parse_head = outer;
    r
}

// Whether the `{` after `Name.Case` holds the case's fields. `{}` and `{ x }`
// are the block where one follows: `if c == Color.Red { x }`.
def case_fields(toks: [Tok], p: long) -> bool {
    if !is_punct(toks, p, "{") { return false }
    if tv(toks, p + 2) == ":" { return true }
    if tline(toks, p) != tline(toks, p - 1) { return false }
    let empty = is_punct(toks, p + 1, "}");
    if !empty && tt(toks, p + 1) != K.id { return false }
    if !empty && is_punct(toks, p + 2, ",") { return true }
    if !empty && !is_punct(toks, p + 2, "}") { return false }
    parse_head < 0 || open_brackets(toks, parse_head, p) > 0
}

// `e is T`, or `e is A | B`; p is at `is`. A `?` after the type is the
// conditional's, not an option.
def parse_is(toks: [Tok], e: Node, p: long) -> Parsed {
    let ts: [Type] = [];
    let pos = p;
    while pos == p || (is_op(toks, pos, "|") && tt(toks, pos + 1) == K.id) {
        let t = parse_type_name(toks, pos + 1, false);
        let err = type_err(t.node);
        if err.k == K.err { return res(err, t.pos) }
        ts += t.node;
        pos = t.pos;
    }
    let typ = ts[0];
    if len(ts) > 1 { typ = { k: K.tunion, ts } }
    res({ eid: 0, k: K.rectest, e, typ, line: tline(toks, p), col: tcol(toks, p) }, pos)
}

let unest = 0;

def parse_unary(toks: [Tok], p: long) -> Parsed {
    if (is_op(toks, p, "-") || is_op(toks, p, "!") || is_op(toks, p, "~") || is_op(toks, p, "&") || is_op(toks, p, "*") || is_op(toks, p, "++") || is_op(toks, p, "--")) {
        unest++;
        if (unest > MAX_NEST * 2) { too_deep("an expression", tline(toks, p), tcol(toks, p)); };
        let r = parse_unary_go(toks, p);
        unest--;
        return r;
    };
    parse_unary_go(toks, p)
};

def parse_unary_go(toks: [Tok], p: long) -> Parsed {
    if (is_kw(toks, p, "try")) {
        let ln = tline(toks, p);
        let cl = tcol(toks, p);
        nest++;
        if (nest > MAX_NEST) { too_deep("an expression", ln, cl); };
        if (is_punct(toks, p + 1, "{")) {
            let body = parse_block(toks, p + 1);
            if tv(toks, body.pos) == "catch" && tt(toks, body.pos + 1) == K.id && is_op(toks, body.pos + 2, "=>") {
                let handler = parse_expr(toks, body.pos + 3);
                nest--;
                return res({ eid: 0, k: K.trycatch, body: body.node, handler: handler.node,
                    name: tv(toks, body.pos + 1), block: true, binding: true, line: ln, col: cl }, handler.pos)
            }
            if (tt(toks, body.pos) == K.id && tv(toks, body.pos) == "catch" && is_punct(toks, body.pos + 1, "{")) {
                let h = parse_match(toks, { eid: 0, k: K.void, line: ln, col: cl }, body.pos + 1, ln, cl);
                let hstmts = (h.node as Block).stmts;
                let hname = (hstmts[0] as Decl).name;
                nest--;
                return res({ eid: 0, k: K.trycatch, body: body.node, handler: hstmts[1], name: hname, block: true, binding: false, line: ln, col: cl }, h.pos);
            };
            nest--;
            return res({ eid: 0, k: K.un, op: "try", e: body.node, line: ln, col: cl }, body.pos);
        };
        let inner = parse_unary(toks, p + 1);
        if tv(toks, inner.pos) == "catch" && tt(toks, inner.pos + 1) == K.id && is_op(toks, inner.pos + 2, "=>") {
            let handler = parse_expr(toks, inner.pos + 3);
            nest--;
            return res({ eid: 0, k: K.trycatch, body: inner.node, handler: handler.node,
                name: tv(toks, inner.pos + 1), block: false, binding: true, line: ln, col: cl }, handler.pos)
        }
        if (tt(toks, inner.pos) == K.id && tv(toks, inner.pos) == "catch" && is_punct(toks, inner.pos + 1, "{")) {
            let h = parse_match(toks, { eid: 0, k: K.void, line: ln, col: cl }, inner.pos + 1, ln, cl);
            let hstmts = (h.node as Block).stmts;
            let hname = (hstmts[0] as Decl).name;
            nest--;
            return res({ eid: 0, k: K.trycatch, body: inner.node, handler: hstmts[1], name: hname, block: false, binding: false, line: ln, col: cl }, h.pos);
        };
        nest--;
        res({ eid: 0, k: K.un, op: "try", e: inner.node, line: ln, col: cl }, inner.pos)
    } else if (is_op(toks, p, "-")) {
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.un, op: tv(toks, p), e: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else if (is_op(toks, p, "!")) {
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.un, op: tv(toks, p), e: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else if (is_op(toks, p, "~")) {
        // bitwise not: ~x
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.un, op: tv(toks, p), e: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else if (is_op(toks, p, "&")) {
        // address-of: &x
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.addr, e: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else if (is_op(toks, p, "*")) {
        // dereference: *p
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.deref, e: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else if (is_op(toks, p, "++")) {
        // ++x — prefix: the NEW value is the expression's value
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.incdec, op: "++", pre: true, tgt: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else if (is_op(toks, p, "--")) {
        let inner = parse_unary(toks, p + 1);
        res({ eid: 0, k: K.incdec, op: "--", pre: true, tgt: inner.node, line: tline(toks, p), col: tcol(toks, p) }, inner.pos)
    } else {
        parse_postfix(toks, p)
    }
};

// The recursive walks count their depth (tags.y MAX_NEST): a program
// nested past the limit stops with the position that was too deep instead
// of running the stack out. Each guard is a wrapper, so the one return path
// decrements again.
def parse_expr(toks: [Tok], p: long) -> Parsed {
    nest++;
    if (nest > MAX_NEST) { too_deep("an expression", tline(toks, p), tcol(toks, p)); };
    let r = parse_expr_go(toks, p);
    nest--;
    r
};

def parse_expr_go(toks: [Tok], p: long) -> Parsed {
    let c = parse_binary(toks, p, 1);
    if (is_op(toks, c.pos, "??")) {
        let ln = tline(toks, c.pos);
        let cl = tcol(toks, c.pos);
        let name = "$fallback" + ln as str + "_" + cl as str;
        let id: Node = { eid: 0, k: K.id, v: name, line: ln, col: cl };
        let right = parse_expr(toks, c.pos + 1);
        let test = mk_call({ eid: 0, k: K.id, v: "is_some", line: ln, col: cl }, [id], ln, cl);
        let val = mk_call({ eid: 0, k: K.id, v: "unwrap", line: ln, col: cl }, [id], ln, cl);
        let stmts: [Node] = [let_node(name, c.node, ln, cl)];
        stmts += { eid: 0, k: K.kw_if, cond: test, then: block1(val, ln, cl), els: block1(right.node, ln, cl), has_else: true, line: ln, col: cl };
        res({ eid: 0, k: K.block, stmts: stmts, line: ln, col: cl }, right.pos)
    } else if (is_op(toks, c.pos, "?")) {
        if (is_punct(toks, c.pos + 1, "[") && tcol(toks, c.pos + 1) == tcol(toks, c.pos) + 1) {
            res({ eid: 0, k: K.err, msg: "'?[' is not a conditional: write '?.[' to propagate into a subscript (x?.[i])", line: tline(toks, c.pos), col: tcol(toks, c.pos) }, c.pos)
        } else {
            parse_ternary(toks, c.node, c.pos)
        }
    } else {
        c
    }
};

// `c ? a : b` -- the lowest-precedence operator, right-associative. It IS
// `if (c) { a } else { b }`: arms that disagree make it void.
def parse_ternary(toks: [Tok], cond: Node, q: long) -> Parsed {
    let ln = tline(toks, q);
    let cl = tcol(toks, q);
    let a = parse_expr(toks, q + 1);
    let apos = a.pos;
    if (is_punct(toks, apos, ":")) {
        let b = parse_expr(toks, apos + 1);
        res({ eid: 0, k: K.kw_if, cond: cond, then: block1(a.node, ln, cl), els: block1(b.node, ln, cl), has_else: true, line: ln, col: cl }, b.pos)
    } else {
        res({ eid: 0, k: K.err, msg: "expected ':' in conditional expression, got '" + tv(toks, apos) + "'", line: tline(toks, apos), col: tcol(toks, apos) }, apos)
    }
};

// A block holding one expression (its value).
def block1(e: Node, ln: long, cl: long) -> Block {
    let one: [Node] = [];
    one += e;
    { eid: 0, k: K.block, stmts: one, line: ln, col: cl }
};

// ── compound literals ────────────────────────────────────────────────────

// The size in `[v; n]` and `[T; n]`: a decimal or radix integer literal
// from 0 to 2147483647 (2^31 - 1). Its value, or -1 for any other num
// token (a float, a larger number).
def size_lit(s: str) -> long {
    let radix = radix_of(s);
    let i = 0;
    if (radix == 0) { radix = 10; } else { i = 2; };
    let v = 0;
    while (i < len(s) && v >= 0) {
        let o = s[i];
        // the digit's value: `.`, `e` (and a hex digit in a decimal) are
        // past the radix
        let d = 99;
        if (o >= '0' && o <= '9') { d = o - '0'; }
        else if (o >= 'a' && o <= 'f') { d = o - 'a' + 10; }
        else if (o >= 'A' && o <= 'F') { d = o - 'A' + 10; };
        if (o == '_') {
            // a radix literal keeps its `_` separators
        } else if (d >= radix || v > (2147483647 - d) / radix) {
            v = -1;
        } else {
            v = v * radix + d;
        };
        i++;
    };
    v
};

def parse_array(toks: [Tok], p: long) -> Parsed {
    // p is AT '['. Forms: [] and [a, b] (heap literals, later),
    // [v; n] (stack repeat: n copies of v — the native array form).
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if (is_punct(toks, p + 1, "]")) {
        res({ eid: 0, k: K.array, elems: [], line: ln, col: cl }, p + 2)
    } else {
        let first = parse_expr(toks, p + 1);
        let pos = first.pos;
        if (is_punct(toks, pos, ";")) {
            // repeat: the size is an integer literal (size_lit); anything
            // else is parsed past and reported where it starts.
            let at = pos + 1;
            let n = -1;
            if (tt(toks, at) == K.num) { n = size_lit(tv(toks, at)); };
            if (n >= 0) {
                close_res(toks, at + 1, "]", { eid: 0, k: K.arrrep, v: first.node, n: n, line: ln, col: cl })
            } else {
                close_res(toks, (parse_expr(toks, at)).pos, "]", expect_err(toks, at, "an array size (an integer literal from 0 to 2147483647)"))
            }
        } else {
            // literal, with trailing-comma tolerance
            let elems = [first.node];
            let go = true;
            if (!(is_punct(toks, pos, ","))) { go = false; };
            while (go) {
                pos = pos + 1;  // skip ','
                if (is_punct(toks, pos, "]")) {
                    go = false;
                } else {
                    let e = parse_expr(toks, pos);
                    elems += e.node;
                    pos = e.pos;
                    go = is_punct(toks, pos, ",");
                };
            };
            // Same guard as sep_by: a token that is neither ',' nor ']'
            // means the stream is malformed, and dropping it silently would
            // compile `[1, 2 zzz]` as `[1, 2]`.
            if (!(is_punct(toks, pos, "]"))) {
                elems += { eid: 0, k: K.err, msg: "unexpected " + tok_desc(toks, pos) + " (expected ',' or ']')", line: tline(toks, pos), col: tcol(toks, pos) };
            };
            res({ eid: 0, k: K.array, elems: elems, line: ln, col: cl }, skip_close(toks, pos, "]"))
        }
    }
};

// `{` in expression position is ambiguous: a record literal (`{a: 1}`) or a
// block expression (`{ let t = 1; t + 1 }`). Only `{}`, `{key: ...}`,
// `{"key": ...}` and the shorthand `{x, ...}` are records; everything else
// (`{ x }` included) is a block.
def brace_is_map(toks: [Tok], p: long) -> bool {
    if (is_punct(toks, p + 1, "}")) {
        true
    } else {
        let k = tt(toks, p + 1);
        if (k == K.id) {
            is_punct(toks, p + 2, ":") || is_punct(toks, p + 2, ",")
        } else if (k == K.str) {
            is_punct(toks, p + 2, ":")
        } else if (k == K.kw) {
            is_punct(toks, p + 2, ":")
        } else if (k == K.num) {
            is_punct(toks, p + 2, ":")
        } else if (is_op(toks, p + 1, "..")) {
            // `...obj` (lexed as `..` + `.`) opens a record literal
            true
        } else {
            false
        }
    }
};

def parse_map(toks: [Tok], p: long) -> Parsed {
    // p is AT '{'
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let keys: [str] = [];
    let vals: [Node] = [];
    let is_map = false;
    let pos = p + 1;
    let bad = false;
    if (is_punct(toks, pos, "}")) {
        res(maplit_node(is_map, keys, vals, ln, cl), pos + 1)
    } else {
        while (true) {
            if (is_punct(toks, pos, "}")) {
                break;
            } else {
                // A quoted key makes a MAP literal ({k: K.map}); identifier
                // keys stay record fields ({k: K.rec}).
                if (!(is_map)) {
                    is_map = tt(toks, pos) == K.str;
                };
                // Spread `...obj` lexes as `..` + `.`; the entry is
                // recorded under the "..." key with the source record as
                // its value (the checker and emitter merge it statically).
                let key = tv(toks, pos);
                let kt = tt(toks, pos);
                if (key == "..") {
                    key = "...";
                    pos = pos + 2;
                } else if (kt in [K.id, K.str, K.kw, K.num]) {
                    if (is_punct(toks, pos + 1, ":")) {
                        pos = pos + 2;
                    } else if (kt == K.id && (is_punct(toks, pos + 1, ",") || is_punct(toks, pos + 1, "}"))) {
                        // `{x, y}` is `{x: x, y: y}`: the name is parsed
                        // again below, as the value.
                    } else {
                        keys += key;
                        vals += expect_err(toks, pos + 1, "':' after the key");
                        bad = true;
                    };
                } else {
                    keys += key;
                    vals += expect_err(toks, pos, "a key");
                    bad = true;
                };
                if (bad) {
                    break;
                } else {
                    let e = parse_expr(toks, pos);
                    keys += key;
                    vals += e.node;
                    pos = e.pos;
                    if (is_punct(toks, pos, ",")) { pos = pos + 1; } else { break; };
                };
            };
        };
        if (bad) {
            res(maplit_node(is_map, keys, vals, ln, cl), pos)
        } else {
            close_res(toks, pos, "}", maplit_node(is_map, keys, vals, ln, cl))
        }
    }
};

// `{a: 1}` is a record ({k: K.rec}), `{"a": 1}` a map ({k: K.map}).
def maplit_node(is_map: bool, keys: [str], vals: [Node], ln: long, cl: long) -> RecLit {
    if (is_map) { { eid: 0, k: K.map, keys: keys, vals: vals, line: ln, col: cl } }
    else { { eid: 0, k: K.rec, keys: keys, vals: vals, line: ln, col: cl } }
};

// ── type parsing ─────────────────────────────────────────────────────────

def parse_type_node(toks: [Tok], p: long, storage: bool = false) -> PType {
    nest++;
    if (nest > MAX_NEST) { too_deep("a type", tline(toks, p), tcol(toks, p)); };
    let r = parse_type_node_go(toks, p, storage);
    nest--;
    r
};

def parse_type_node_go(toks: [Tok], p: long, storage: bool) -> PType {
    if (tv(toks, p) == "readonly") {
        let inner = parse_type_node(toks, p + 1, storage);
        return tres({ k: K.treadonly, of: inner.node }, inner.pos);
    };
    if (is_op(toks, p, "*")) {
        let inner = parse_type_node(toks, p + 1, true);
        parse_type_tail(toks, inner.pos, ({ k: K.tptr, to: inner.node }))
    } else if (is_punct(toks, p, "[")) {
        // array type: [T] (heap, later) or [T; N] (stack repeat, native now).
        // N must be a num literal (else -1 sentinel, rejected by checker).
        parse_type_array(toks, p)
    } else if (is_punct(toks, p, "(")) {
        // parenthesized / function-param list: (T, T)
        parse_type_params(toks, p)
    } else if (is_punct(toks, p, "{")) {
        // record type: { field: T, ... }
        parse_type_record(toks, p)
    } else {
        let atom = parse_type_name(toks, p, storage);
        if (tt(toks, atom.pos) == K.op) { parse_type_tail(toks, atom.pos, atom.node) } else { atom }
    }
};

def parse_type_array(toks: [Tok], p: long, packed_field: bool = false) -> PType {
    let inner = parse_type_node(toks, p + 1, packed_field);
    if (is_punct(toks, inner.pos, ";")) {
        let np = inner.pos + 1;
        let n = -1;
        if (tt(toks, np) == K.num) { n = size_lit(tv(toks, np)); };
        if (n >= 0) {
            let fc = tclose_res(toks, np + 1, "]", { k: K.tarrfix, of: inner.node, n: n });
            parse_type_tail(toks, fc.pos, fc.node)
        } else {
            tres(terr_at(toks, np, "an array size (an integer literal from 0 to 2147483647)"), np)
        }
    } else {
        let ac = tclose_res(toks, inner.pos, "]", { k: K.tarr, of: inner.node });
        parse_type_tail(toks, ac.pos, ac.node)
    }
};

// A malformed type: the parser plants `terr` and the declaration that owns
// the annotation turns it into an `err` node (type_err below), so the
// checker never sees a terr.
def terr_at(toks: [Tok], p: long, what: str) -> Err {
    { eid: 0, k: K.terr, msg: "expected " + what + " in a type, got " + tok_desc(toks, p), line: tline(toks, p), col: tcol(toks, p) }
};

// close_res for types.
def tclose_res(toks: [Tok], p: long, closer: str, tnode: Type) -> PType {
    if (is_punct(toks, p, closer)) {
        tres(tnode, p + 1)
    } else {
        tres(terr_at(toks, p, "'" + closer + "'"), p)
    }
};

// The first `terr` in a parsed annotation, as an `err` node at its
// position -- `void` when the type is well formed.
def type_err(t: Type) -> Node {
    let k: long = t.k;
    if (k == K.terr) {
        let e = t as Err;
        let node: Node = { eid: 0, k: K.err, msg: e.msg, line: e.line, col: e.col };
        node
    }
    else if (k == K.tptr || k == K.tmmio) {
        let ptr = t as TPtr;
        type_err(ptr.to)
    }
    else if (k == K.tarr || k == K.tset || k == K.treadonly || k == K.tdistinct) {
        let arr = t as TOf;
        type_err(arr.of)
    }
    else if (k == K.tarrfix || k == K.tview) {
        let arr = t as TFix;
        type_err(arr.of)
    }
    else if (k == K.topt) {
        let opt = t as TOf;
        type_err(opt.of)
    }
    else if (k == K.tmap) {
        let map = t as TMap;
        type_err_then(type_err(map.key), map.of)
    }
    else if (k == K.trec) {
        let rec = t as TRec;
        type_err_fields(rec.fields)
    }
    else if (k == K.tpack) {
        let pk = t as TPack;
        type_err_fields(pk.fields)
    }
    else if (k == K.tfunc) {
        let func = t as TFunc;
        type_err_then(type_err_list(func.args), func.ret)
    }
    else if (k == K.tparams || k == K.tunion) {
        let list = t as TList;
        type_err_list(list.ts)
    }
    else {
        let node: Node = { eid: 0, k: K.void, line: 1, col: 1 };
        node
    }
};

// `first` when it is an error, else the first error in `t`.
def type_err_then(first: Node, t: Type) -> Node {
    if (first.k == K.err) { first } else { type_err(t) }
};

def type_err_list(ts: [Type]) -> Node {
    let out: Node = { eid: 0, k: K.void, line: 1, col: 1 };
    ts.foreach((e) => {
        if (out.k == K.void) { out = type_err(e); }
    });
    out
};

def type_err_fields(fs: [Field]) -> Node {
    let out: Node = { eid: 0, k: K.void, line: 1, col: 1 };
    for i in 0..len(fs) {
        if (out.k == K.void) { out = type_err(fs[i].typ); }
    };
    out
};

def parse_type_params(toks: [Tok], p: long) -> PType {
    let ts: [Type] = [];
    let pos = p + 1;  // skip '('
    if (!is_punct(toks, pos, ")")) {
        while (true) {
            if (is_punct(toks, pos, ")")) {
                break;
            } else {
                let t = parse_type_node(toks, pos);
                ts += t.node;
                pos = t.pos;
                if (is_punct(toks, pos, ",")) { pos = pos + 1; } else { break; };
            };
        };
    };
    if (is_punct(toks, pos, ")")) {
        parse_type_tparams(toks, pos + 1, ts)
    } else {
        tres(terr_at(toks, pos, "')'"), pos)
    }
};

// Parent lists are greedy. Parenthesize an extended type to end it
// before another bare named type in a tuple or type argument list.
def another_parent(toks: [Tok], comma: long) -> bool {
    is_punct(toks, comma, ",") && tt(toks, comma + 1) == K.id
        && !(tv(toks, comma + 1) in type_word_names())
        && !is_punct(toks, comma + 2, ":")
        && !(is_op(toks, comma + 2, "?") && is_punct(toks, comma + 3, ":"))
}

// With `closer`, the fields of an enum (`(...)`) or of a case, which may have
// defaults.
def parse_type_record(toks: [Tok], p: long, closer: str = "") -> PType {
    // `{ f: T, ... }` is a record shape; `{ K => V }` is a map type.
    let fields: [Field] = [];
    let pos = p + 1;  // skip '{'
    let end = closer == "" ? "}" : closer;
    if (!is_punct(toks, pos, end)) {
        while (true) {
            if (is_punct(toks, pos, end)) {
                break;
            } else {
                if (closer != ")" && len(fields) == 0) {
                    if (is_name_tok(toks, pos) && is_op(toks, pos + 1, "=>")) {
                        let kt = parse_type_name(toks, pos, false).node;
                        let vt = parse_type_node(toks, pos + 2);
                        let mc = tclose_res(toks, vt.pos, "}", { k: K.tmap, key: kt, of: vt.node });
                        return if (closer == "") { parse_type_tail(toks, mc.pos, mc.node) } else { mc };
                    };
                    if (closer == "") {
                        let is_rec_field = is_name_tok(toks, pos) && (is_punct(toks, pos + 1, ":") || (is_op(toks, pos + 1, "?") && is_punct(toks, pos + 2, ":")));
                        if (!is_rec_field) {
                            let et = parse_type_node(toks, pos);
                            if (is_op(toks, et.pos, "=>")) {
                                let vt = parse_type_node(toks, et.pos + 1);
                                let mc = tclose_res(toks, vt.pos, "}", { k: K.tmap, key: et.node, of: vt.node });
                                return parse_type_tail(toks, mc.pos, mc.node);
                            };
                            let sc = tclose_res(toks, et.pos, "}", { k: K.tset, of: et.node });
                            return parse_type_tail(toks, sc.pos, sc.node);
                        };
                    };
                };
                let fname = tv(toks, pos);
                if (!is_name_tok(toks, pos)) {
                    return tres(terr_at(toks, pos, "a field name"), pos);
                };
                // `name?: T`: an optional field, of type T?
                let fopt = is_op(toks, pos + 1, "?");
                let cpos = pos + 1;
                if (fopt) { cpos = pos + 2; };
                // `name = literal`: the default gives the type
                let bare = closer != "" && !fopt && is_op(toks, cpos, "=");
                if (!is_punct(toks, cpos, ":") && !bare) {
                    return tres(terr_at(toks, cpos, "':'"), cpos);
                };
                let ft: PType = { node: { k: K.tnone }, pos: cpos };
                if !bare { ft = parse_type_node(toks, cpos + 1) }  // skip name and ':'
                let fty: Type = ft.node;
                if (fopt) { fty = topt_of(fty); };
                pos = ft.pos;
                let init: str? = none;
                if closer != "" && is_op(toks, pos, "=") {
                    let value = parse_unary(toks, pos + 1);
                    let found = default_type(value.node);
                    if bare { fty = found }
                    if found.k == K.tnone {
                        return tres({ eid: 0, k: K.terr, msg: "default value of field '" + fname + "' must be a literal or an enum case", line: tline(toks, pos + 1), col: tcol(toks, pos + 1) }, value.pos)
                    }
                    init = some(litt.lit_code(value.node));
                    pos = value.pos;
                }
                fields += { name: fname, opt: fopt, typ: fty, init };
                // fields are separated by `,` or `;` (a trailing one is fine)
                if (is_punct(toks, pos, ",") || is_punct(toks, pos, ";")) { pos = pos + 1; } else { break; };
            };
        };
    };
    let rc = tclose_res(toks, pos, end, { k: K.trec, fields: fields });
    if end == ")" { return rc }
    // An unspellable field retains each parent until names are qualified.
    // A comma before a labelled field or parameter belongs to the outer list.
    if rc.node.k == K.trec && tv(toks, rc.pos) == "extends" && tt(toks, rc.pos + 1) == K.id {
        let parents: [Field] = [];
        pos = rc.pos;
        while true {
            let base = parse_type_name(toks, pos + 1, false);
            if base.node.k != K.tname { return tres(terr_at(toks, pos + 1, "a named record parent"), base.pos) }
            parents += { name: "$extends", opt: false, typ: base.node };
            pos = base.pos;
            if !another_parent(toks, pos) { break }
        }
        parents += fields;
        return parse_type_tail(toks, pos, { k: K.trec, fields: parents })
    }
    parse_type_tail(toks, rc.pos, rc.node)
};

// `packed` and `value` both preserve declaration order. TPack.bk is
// negative for a plain value, zero for packed bytes, positive for bits.
def parse_pack_body(toks: [Tok], p: long, plain: bool) -> PType {
    let fields: [Field] = [];
    let pos = p + 1;
    let bad: [Err] = [];
    let badpos = p;
    while (len(bad) == 0) {
        if (is_punct(toks, pos, "}")) { break; };
        if (!is_name_tok(toks, pos)) {
            bad += terr_at(toks, pos, "a field name");
            badpos = pos;
        } else if (!is_punct(toks, pos + 1, ":")) {
            bad += terr_at(toks, pos + 1, "':'");
            badpos = pos + 1;
        } else {
            let fname = tv(toks, pos);
            let ft = if (is_punct(toks, pos + 2, "[")) { parse_type_array(toks, pos + 2, true) }
                else { parse_type_node(toks, pos + 2, true) };
            let dup = false;
            foreach (f in fields) { if (f.name == fname) { dup = true; }; };
            if (dup) {
                let kind = plain ? "value" : "packed";
                bad += { eid: 0, k: K.terr, msg: "duplicate field '" + fname + "' in a " + kind + " record", line: tline(toks, pos), col: tcol(toks, pos) };
                badpos = pos;
            } else {
                fields += { name: fname, opt: false, typ: ft.node };
                pos = ft.pos;
                if (is_punct(toks, pos, ",") || is_punct(toks, pos, ";")) { pos = pos + 1; } else { break; };
            };
        };
    };
    if (len(bad) > 0) {
        tres(bad[0], badpos)
    } else {
        let pk: TPack = { k: K.tpack, fields: fields, bk: plain ? -1 : 0 };
        tclose_res(toks, pos, "}", pk)
    }
};

// `bits u8 { ready, error, mode: 3, _: 2 }` with p at the backing word and bk its
// bytes: each name takes the next bits from the least significant end, one bit
// unless a width follows; `_` skips bits.
def parse_bits_body(toks: [Tok], p: long, bk: long) -> PType {
    let fields: [Field] = [];
    let pos = p + 2;
    let used = 0;
    let bad: [Err] = [];
    let badpos = p;
    while (len(bad) == 0) {
        if (is_punct(toks, pos, "}")) { break; };
        if (!is_name_tok(toks, pos)) {
            bad += terr_at(toks, pos, "a bit name");
            badpos = pos;
        } else {
            let fname = tv(toks, pos);
            let w = 1;
            let np = pos + 1;
            if (is_punct(toks, np, ":")) {
                if (tt(toks, np + 1) == K.num) { w = size_lit(tv(toks, np + 1)); np = np + 2; }
                else { w = -1; };
            };
            let dup = false;
            if (fname != "_") { foreach (f in fields) { if (f.name == fname) { dup = true; }; }; };
            if (w < 1 || w > 64) {
                bad += { eid: 0, k: K.terr, msg: "a bit width from 1 to 64", line: tline(toks, np), col: tcol(toks, np) };
                badpos = np;
            } else if (dup) {
                bad += { eid: 0, k: K.terr, msg: "duplicate bit '" + fname + "'", line: tline(toks, pos), col: tcol(toks, pos) };
                badpos = pos;
            } else if (used + w > bk * 8) {
                bad += { eid: 0, k: K.terr, msg: "the bits overflow the " + (bk * 8) as str + "-bit backing integer", line: tline(toks, pos), col: tcol(toks, pos) };
                badpos = pos;
            } else {
                let wi: TInt = { k: K.tint, w: w, sg: false, be: false };
                let wt: Type = wi;
                fields += { name: fname, opt: false, typ: wt };
                used = used + w;
                pos = np;
                if (is_punct(toks, pos, ",") || is_punct(toks, pos, ";")) { pos = pos + 1; } else { break; };
            };
        };
    };
    if (len(bad) > 0) {
        tres(bad[0], badpos)
    } else {
        let pk: TPack = { k: K.tpack, fields: fields, bk: bk };
        tclose_res(toks, pos, "}", pk)
    }
};

// Descriptor size is linear in the rank and bounded for frame layout.
def max_view_rank() -> long { 1024 };
def type_word_names() -> [str] { langschema.BUILTIN_TYPES }
def result_type_names() -> [str] { langschema.BUILTIN_GENERIC_TYPES }

// "not a type word": one shared node, so the common answer allocates nothing.
let PTYPE_NONE: Type = { k: K.tnone };

def sized_int_type(nm: str) -> Type {
    let n = len(nm);
    if (n < 2) { return PTYPE_NONE; };
    if (nm[0] != 'i' && nm[0] != 'u') { return PTYPE_NONE; };
    let sg = nm[0] == 'i';
    let bits = nm[1:n];
    let be = false;
    let suffixed = false;
    if (n > 3) {
        let tail = nm[n - 2:n];
        if (tail == "be") { be = true; suffixed = true; bits = nm[1:n - 2]; }
        else if (tail == "le") { suffixed = true; bits = nm[1:n - 2]; };
    };
    let w = 0;
    if (bits == "8") { w = 1; }
    else if (bits == "16") { w = 2; }
    else if (bits == "32") { w = 4; }
    else if (bits == "64") { w = 8; };
    if (w == 0) { return PTYPE_NONE; };
    if (w == 1) {
        if (suffixed) { return PTYPE_NONE; };
        if (!sg) { let b: Type = { k: K.tbyte }; return b; };
    };
    if (w == 8 && sg && !be) { let l: Type = { k: K.tlong }; return l; };
    let t: TInt = { k: K.tint, w: w, sg: sg, be: be };
    let r: Type = t;
    r
}

// A type name without an option or function suffix. This is also the
// operand of `as` and `to`, including a generic parameter or module alias.
def parse_type_name(toks: [Tok], p: long, storage: bool) -> PType {
    let nm = tv(toks, p);
    if (tt(toks, p) != K.id) { tres(terr_at(toks, p, "a type"), p) }
    else if (is_op(toks, p + 1, ".") && tt(toks, p + 2) == K.id) {
        let name = nm + "." + tv(toks, p + 2);
        if (is_op(toks, p + 3, ".") && tt(toks, p + 4) == K.id) {
            return tres({ k: K.tname, name: name + "." + tv(toks, p + 4) }, p + 5);
        };
        tres({ k: K.tname, name: name }, p + 3)
    }
    else if (nm == "WorkItem") { tres({ k: K.twork }, p + 1) }
    else if (nm == "ShapeError") { tres({ k: K.tshape }, p + 1) }
    else if nm == "MMIO" && is_punct(toks, p + 1, "[") {
        let layout = parse_type_node(toks, p + 2);
        tclose_res(toks, layout.pos, "]", { k: K.tmmio, to: layout.node })
    }
    else if (nm == "View" && is_punct(toks, p + 1, "[")) {
        let elem = parse_type_node(toks, p + 2);
        let sep = elem.pos;
        let rank = (tv(toks, sep + 1) to long) ?? 0;
        if !is_punct(toks, sep, ";") || tt(toks, sep + 1) != K.num || rank <= 0 {
            return tres(terr_at(toks, sep, "a positive view rank after ';'"), sep)
        }
        if rank > max_view_rank() { return tres(terr_at(toks, sep + 1, "a view rank of at most " + max_view_rank() as str), sep + 3) }
        tclose_res(toks, sep + 2, "]", { k: K.tview, of: elem.node, n: rank })
    }
    else if (nm == "long" || nm == "int") { tres({ k: K.tlong }, p + 1) }
    else if (nm == "byte") { tres({ k: K.tbyte }, p + 1) }
    else if (nm == "bool") { tres({ k: K.tbool }, p + 1) }
    else if (nm == "str") { tres({ k: K.tstr }, p + 1) }
    else if (nm == "f32") { tres({ k: K.tf32 }, p + 1) }
    else if (nm == "float") { tres({ k: K.tfloat }, p + 1) }
    else if (nm == "bigint") { tres({ k: K.tbigint }, p + 1) }
    else if (nm == "void") { tres({ k: K.tvoid }, p + 1) }
    else if (nm == "mutex" || nm == "sem") { tres(sync_type(nm), p + 1) }
    else if ((nm == "packed" || nm == "value") && is_punct(toks, p + 1, "{")) { parse_pack_body(toks, p + 1, nm == "value") }
    else if (nm == "bits" && tt(toks, p + 1) == K.id && is_punct(toks, p + 2, "{")
             && tv(toks, p + 1) in ["u8", "u16", "u32", "u64"]) {
        let bn = tv(toks, p + 1);
        let bkb = 1;
        if (bn == "u16") { bkb = 2; } else if (bn == "u32") { bkb = 4; } else if (bn == "u64") { bkb = 8; };
        parse_bits_body(toks, p + 1, bkb)
    }
    else {
        let sz = sized_int_type(nm);
        if (sz.k == K.tnone) { tres(generics.gen_named_type(nm), p + 1) }
        // Test the spelling: a little-endian qualifier has already been
        // canonicalized away in sz (including i64le -> long).
        else if (len(nm) > 3 && (!storage || is_op(toks, p + 1, "?") || is_op(toks, p + 1, "->"))) {
            let bad: Err = { eid: 0, k: K.terr, msg: nm + " is a storage type; use it as a pointer target or in a packed record", line: tline(toks, p), col: tcol(toks, p) };
            tres(bad, p + 1)
        } else { tres(sz, p + 1) }
    }
};

// Function promises: bitmask so more promises can be added without reshaping the AST.
const P_NOALLOC       = 1;
const P_DETERMINISTIC = 2;
const P_PURE          = 4;  // implies P_DETERMINISTIC
const P_COMPUTE       = 8;  // implies P_NOALLOC | P_DETERMINISTIC
const P_TOTAL         = 16; // strict total: no traps/panics/exit/while/unbounded recursion

def promise_bit(name: str) -> long {
    if (name == "noalloc") { P_NOALLOC }
    else if (name == "deterministic") { P_DETERMINISTIC }
    else if (name == "pure") { P_PURE }
    else if (name == "compute") { P_COMPUTE }
    else if (name == "total") { P_TOTAL }
    else { 0 }
};

def promise_expand(eff: long) -> long {
    let e = eff;
    if ((e & P_PURE) != 0) { e = e | P_DETERMINISTIC; };
    if ((e & P_COMPUTE) != 0) { e = e | P_NOALLOC | P_DETERMINISTIC; };
    e
};

// Compact uppercase badges with subsumption (C hides N,D; P hides D) in C,P,T,N,D order.
def promise_badges(eff: long) -> str {
    let e = promise_expand(eff);
    let out = "";
    if ((e & P_COMPUTE) != 0) { out += "C"; };
    if ((e & P_PURE) != 0) { out += "P"; };
    if ((e & P_TOTAL) != 0) { out += "T"; };
    if ((e & P_NOALLOC) != 0 && (e & P_COMPUTE) == 0) { out += "N"; };
    if ((e & P_DETERMINISTIC) != 0 && (e & P_COMPUTE) == 0 && (e & P_PURE) == 0) { out += "D"; };
    out
};

def promise_words(eff: long) -> str {
    let e = eff;
    let out: [str] = [];
    if ((e & P_COMPUTE) != 0) { out += "compute"; };
    if ((e & P_PURE) != 0) { out += "pure"; };
    if ((e & P_TOTAL) != 0) { out += "total"; };
    if ((e & P_NOALLOC) != 0 && (e & P_COMPUTE) == 0) { out += "noalloc"; };
    if ((e & P_DETERMINISTIC) != 0 && (e & P_COMPUTE) == 0 && (e & P_PURE) == 0) { out += "deterministic"; };
    join(out, " ")
};

def promise_desc(eff: long) -> str {
    let e = promise_expand(eff);
    let badge = promise_badges(e);
    if (badge == "") { return ""; };
    let shown: [str] = [];
    let implied: [str] = [];
    if ((e & P_COMPUTE) != 0) { shown += "compute"; };
    if ((e & P_PURE) != 0) { shown += "pure"; };
    if ((e & P_TOTAL) != 0) { shown += "total"; };
    if ((e & P_NOALLOC) != 0) {
        if ((e & P_COMPUTE) != 0) { implied += "noalloc"; } else { shown += "noalloc"; };
    };
    if ((e & P_DETERMINISTIC) != 0) {
        if ((e & P_COMPUTE) != 0 || (e & P_PURE) != 0) { implied += "deterministic"; } else { shown += "deterministic"; };
    };
    let s = badge + " — " + join(shown, ", ");
    if (len(implied) > 0) { s += " (implies " + join(implied, ", ") + ")"; };
    s
};

def parse_promises(toks: [Tok], p: long) -> { bits: long, pos: long } {
    let bits = 0;
    let pos = p;
    while (tt(toks, pos) == K.id) {
        let b = promise_bit(tv(toks, pos));
        if (b == 0) { break; };
        bits = bits | b;
        pos = pos + 1;
    };
    { bits: bits, pos: pos }
};

// Options bind tighter than the right-associative function arrow.
def parse_type_tail(toks: [Tok], apos: long, anode: Type) -> PType {
    if (is_op(toks, apos, "?")) {
        anode = {k: K.topt, of: anode};
        apos++;
    };
    let pr = parse_promises(toks, apos);
    if (is_op(toks, pr.pos, "->")) {
        let rhs = parse_type_node(toks, pr.pos + 1);
        tres({k: K.tfunc, args: [anode], ret: rhs.node, eff: pr.bits}, rhs.pos)
    } else { tres(anode, apos) }
};

def parse_type_tparams(toks: [Tok], apos: long, ts0: [Type]) -> PType {
    let pr = parse_promises(toks, apos);
    if (is_op(toks, pr.pos, "->")) {
        let rhs = parse_type_node(toks, pr.pos + 1);
        tres({ k: K.tfunc, args: ts0, ret: rhs.node, eff: pr.bits }, rhs.pos)
    } else if (len(ts0) == 1) {
        tres(ts0[0], apos)
    } else {
        // A bare parenthesized type list is a tuple type: a record type
        // with positional field names. The old tparams result was rejected
        // by the checker everywhere; tuples give it a meaning.
        let fields: [Field] = [];
        ts0.foreach((e, ti) => {
            fields += { name: tuple_key(ti), opt: false, typ: e };
        });
        parse_type_tail(toks, apos, { k: K.trec, fields: fields })
    }
};

def parse_type_atom(toks: [Tok], p: long) -> long {
    (parse_type_node(toks, p)).pos
};

def parse_type(toks: [Tok], p: long) -> long {
    let pos = parse_type_atom(toks, p);
    let pr = parse_promises(toks, pos);
    if (is_op(toks, pr.pos, "->")) {
        pos = parse_type(toks, pr.pos + 1);
    };
    pos
};

// ── function literal ─────────────────────────────────────────────────────

// `A | B | ...` -- a union of record types. Accepted where a whole
// annotation is parsed (let, params, returns, `type` declarations); a
// union nested inside another type goes through an alias.
def parse_type_full(toks: [Tok], p: long) -> PType {
    let first = parse_type_node(toks, p);
    if (is_op(toks, first.pos, "|")) {
        let ts: [Type] = [];
        ts += first.node;
        let pos = first.pos;
        while (is_op(toks, pos, "|")) {
            let r = parse_type_node(toks, pos + 1);
            ts += r.node;
            pos = r.pos;
        };
        tres({ k: K.tunion, ts: ts }, pos)
    } else {
        first
    }
};

// T? -- the type an optional parameter `name?: T` has in the body.
def topt_of(t: Type) -> TOf { { k: K.topt, of: t } };

// The type a default value gives: a literal's, or the enum of a case.
def default_type(v: Node) -> Type { v.k == K.dot ? litt.case_owner(v) : litt.lit_type(v) }

def parse_irq_def(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let num = tv(toks, p + 1) to long;
    let v = -1;
    if let some(n) = num { v = n; };
    let pos = p + 2;
    if (v < 0 || v > 15) {
        res({ eid: 0, k: K.err, msg: "an irq line is 0..15 (the 8259's lines, remapped to IDT vectors 32..47)", line: ln, col: cl }, pos)
    } else if (!is_kw(toks, pos, "def")) {
        res({ eid: 0, k: K.err, msg: "expected 'def' after 'irq N': an irq handler is 'irq N def name() -> void { ... }'", line: ln, col: cl }, pos)
    } else {
        parse_irq_finish(parse_func(toks, pos, false), v, ln, cl)
    }
};

// 'cabi' is contextual. Keep the external spelling on the def, not on
// its Y identifier (which can be renamed and overloaded as usual). The
// compiler consumes this marker before native/assembly labels are assigned.
def parse_cabi(toks: [Tok], p: long) -> Parsed {
    let name = tv(toks, p + 1);
    let pos = p + 2;
    if !is_kw(toks, pos, "def") || tt(toks, pos + 1) != K.id {
        return res(expect_err(toks, pos, "'def name' after the C symbol"), pos)
    }
    let r = parse_func(toks, pos, false);
    if r.node.k != K.decl { return r }
    let decl = r.node as Decl;
    let fn = decl.v as Func;
    let why = "";
    if fn.ret.k == K.tnone || fn.ptypes.some(t => t.k == K.tnone) {
        why = "cabi requires explicit parameter and return types"
    } else if fn.defs.some(n => n.k != K.void) {
        why = "cabi parameters cannot be optional or have defaults"
    }
    if why != "" {
        return res({ eid: 0, k: K.err, msg: why, line: decl.line, col: decl.col }, r.pos)
    }
    fn.label = "cabi:" + name;
    r
}

// The def parsed; record it, or say why not.  A declaration already carrying
// the name, or a line already carrying a handler, is an error here rather
// than a duplicate stub label from the assembler.
def parse_irq_finish(f: Parsed, v: long, ln: long, cl: long) -> Parsed {
    if (f.node.k != K.decl) {
        res(f.node, f.pos)
    } else {
        parse_irq_record(f, v, ln, cl)
    }
};

def parse_irq_record(f: Parsed, v: long, ln: long, cl: long) -> Parsed {
    let d = f.node as Decl;
    if (d.kind != "def" || len(d.name) == 0) {
        res(f.node, f.pos)
    } else if (kernel_irq_line(d.name) >= 0) {
        res({ eid: 0, k: K.err, msg: "'" + d.name + "' is declared for irq line " + kernel_irq_line(d.name) as str + " twice", line: ln, col: cl }, f.pos)
    } else {
        // An index loop, not foreach: a foreach closure comparing its element
        // to a captured value is broken in this compiler (see the bug note in
        // target.y) and silently answers false.
        let dup = false;
        let i = 0;
        while (i < len(res_irqs)) {
            if (res_irqs[i].line == v) { dup = true; };
            i++;
        };
        if (dup) {
            res({ eid: 0, k: K.err, msg: "irq line " + v as str + " already has a handler", line: ln, col: cl }, f.pos)
        } else {
            res_irqs += { line: v, name: d.name };
            res(f.node, f.pos)
        }
    }
};

// Monotonic ID for parsed methods, operators, and constructors. Using a
// counter instead of raw token offset avoids collisions in gen_parse_decl.
let method_seq = 0;
def next_method_id() -> str {
    method_seq = method_seq + 1;
    method_seq as str
};

// `new T(...)` or `new mod.T(...)` (not `new(...)` or `new = ...` or `new[i]`).
def ctor_call_start(toks: [Tok], p: long) -> bool {
    if (tt(toks, p + 1) != K.id) { return false; };
    let end = p + 2;
    if (is_op(toks, end, ".") && tt(toks, end + 1) == K.id) { end += 2; };
    is_punct(toks, end, "(")
};

// `def new T(...)` or `def new mod.T(...)` (distinguished from `def new(...)`).
def ctor_decl_start(toks: [Tok], p: long) -> bool {
    if (tt(toks, p + 1) != K.id || tv(toks, p + 1) != "new" || tt(toks, p + 2) != K.id) { return false; };
    let end = p + 3;
    if (is_op(toks, end, ".") && tt(toks, end + 1) == K.id) { end += 2; };
    is_punct(toks, end, "(")
};

// An anonymous def also starts with `def (`. Only a named, explicitly
// typed receiver followed by the method name opens a second parameter list.
def method_start(toks: [Tok], p: long) -> bool {
    if (!is_punct(toks, p + 1, "(") || tt(toks, p + 2) != K.id ||
        !is_punct(toks, p + 3, ":") || tt(toks, p + 4) != K.id) { return false; };
    let end = p + 5;
    if (is_op(toks, end, ".") && tt(toks, end + 1) == K.id) { end += 2; };
    if (is_op(toks, end, "<")) {
        let depth = 1;
        end += 1;
        while (depth > 0 && tt(toks, end) != K.eof) {
            if (is_op(toks, end, "<")) { depth++; }
            else if (tt(toks, end) == K.op && tv(toks, end).starts_with(">")) {
                let s = tv(toks, end);
                let j = 0;
                while (j < len(s) && s[j] == '>') { depth--; j++; };
            };
            end++;
        };
    };
    if !is_punct(toks, end, ")") { return false }
    let pos = end + 1;
    if tv(toks, pos) in ["get", "set"] && tt(toks, pos + 1) == K.id { pos++; };
    (tt(toks, pos) == K.id || operator_name(toks, pos)) && is_punct(toks, pos + 1, "(")
};

// The operators a program can define, each with the word for its label:
// `def (a: Vec) + (b: Vec) { ... }`, and `def -(a: Vec) { ... }` for one operand.
const OPERATORS: {str => str} = { "+": "add", "-": "sub", "*": "mul", "/": "div", "%": "mod", "&": "and", "|": "or", "^": "xor", "~": "not", "<<": "shl", ">>": "shr", ">>>": "ushr", "<": "less" };
def operator_word(op: str) -> str { OPERATORS[op] ?? "" }
def operator_name(toks: [Tok], p: long) -> bool { tt(toks, p) == K.op && !(tv(toks, p) in ["->", "=>", "=", "?", "."]) }
def prefix_operator(toks: [Tok], p: long) -> bool { operator_name(toks, p + 1) && is_punct(toks, p + 2, "(") }

// Why an operator cannot be defined, or "".
def operator_refused(op: str) -> str {
    if op in ["==", "!="] { return "'" + op + "' always compares what two values hold and cannot be defined" }
    if op in [">", "<=", ">="] { return "define '<' instead: '>', '<=' and '>=' follow from it" }
    if op.ends_with("=") && operator_word(op[:len(op) - 1]) != "" { return "define '" + op[:len(op) - 1] + "' instead: '" + op + "' follows from it" }
    operator_word(op) == "" ? "operator '" + op + "' cannot be defined" : ""
}

// Keep each receiver declaration distinct for dot lookup. The renamer
// also exposes its source spelling for calls and function values.
def method_key(name: str) -> str {
    let i = index_of(name, "#method#");
    if (i < 0) { return ""; };
    let rest = name[i + 8:];
    rest[:index_of(rest, "#")]
};

// Accessors use the same function ABI, visibility and source key as
// methods, but do not create free-function aliases.
def accessor_kind(name: str) -> str {
    if name.contains("##get#") { "get" }
    else if name.contains("##set#") { "set" }
    else { "" }
}

def ctor_key(name: str) -> str {
    let i = index_of(name, "#ctor#");
    if (i < 0) { return ""; };
    let rest = name[i + 6:];
    rest[:index_of(rest, "#")]
};

// The driver may consume a declaration index instead of a full syntax tree.
// Spans refer to the specialized tokens, not byte offsets in the source.
type BodySpan = { index: long, open: long, end: long };
type BodyPlan = { program: GenProgram, spans: [BodySpan], source: str, first_method: long, retry: bool };

def body_plan() -> BodyPlan {
    { program: { toks: [], inserts: [] }, spans: [], source: "", first_method: 0, retry: false }
}

// Only defer balanced, ordinary definitions. Nested definitions can
// allocate method numbers, which must stay in lexical order.
def body_end(ts: [Tok], open: long) -> long {
    if !is_punct(ts, open, "{") { return -1 }
    let depth = 1;
    for i in open + 1..len(ts) {
        let t = ts[i];
        if t.t == K.kw && (t.v == "def" || t.v == "ndef") { return -1 }
        if t.t != K.punct { continue }
        if t.v == "{" { depth++ }
        else if t.v == "}" {
            depth--;
            if !depth { return i + 1 }
        }
    }
    return -1
}

// Keep the original spelling for diagnostics even in a deferred body.
let parse_source = "";

def parse_body(plan: BodyPlan, span: BodySpan) -> Block {
    let previous = parse_source;
    parse_source = plan.source;
    let r = parse_block(plan.program.toks, span.open);
    // Recovery consumed a different range. Restart with normal statement
    // recovery rather than diagnosing the rest against stale boundaries.
    if r.pos != span.end { plan.retry = true }
    parse_source = previous;
    r.node as Block
}

def parse_func(toks: [Tok], p: long, isnat: bool, plan?: BodyPlan) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let nln = ln;   // the name's position; an anonymous def has none of its own
    let ncl = cl;
    let pos = p + 1;  // skip 'def' (or 'ndef', which is a keyword of its own)
    let fname = "";
    // A malformed header plants its errors here; they run first in the body.
    let derrs: [Node] = [];
    let method = !isnat && method_start(toks, p);
    let ctor = !isnat && !method && ctor_decl_start(toks, p);
    let ctor_type: Type = { k: K.tnone };
    let receiver: Type = { k: K.tnone };
    if (method) {
        let r = parse_type_name(toks, p + 4, false);
        receiver = r.node;
        let rpos = r.pos;
        if (is_op(toks, rpos, "<")) {
            // Accepted only during syntax checking of uninstantiated generic methods.
            let depth = 1;
            rpos += 1;
            while (depth > 0 && tt(toks, rpos) != K.eof) {
                if (is_op(toks, rpos, "<")) { depth++; }
                else if (tt(toks, rpos) == K.op && tv(toks, rpos).starts_with(">")) {
                    let s = tv(toks, rpos);
                    let j = 0;
                    while (j < len(s) && s[j] == '>') { depth--; j++; };
                };
                rpos++;
            };
        };
        if (receiver.k != K.tname && tt(toks, rpos + 1) == K.id) {
            derrs += { eid: 0, k: K.err, msg: "a method receiver must have a declared type name", line: tline(toks, p + 4), col: tcol(toks, p + 4) };
        };
        if (tv(toks, p + 2) == "self") {
            derrs += { eid: 0, k: K.err, msg: "'self' names the function, not its receiver", line: tline(toks, p + 2), col: tcol(toks, p + 2) };
        };
        pos = rpos + 1;
    } else if (ctor) {
        let r = parse_type_name(toks, p + 2, false);
        ctor_type = r.node;
        nln = tline(toks, p + 2);
        ncl = tcol(toks, p + 2);
        if (ctor_type.k != K.tname) {
            derrs += { eid: 0, k: K.err, msg: "a constructor must name a declared type", line: nln, col: ncl };
        } else {
            fname = "#ctor#" + (ctor_type as TName).name + "#" + next_method_id();
        };
        pos = r.pos;
    };
    let access = "";
    if method && tv(toks, pos) in ["get", "set"] && tt(toks, pos + 1) == K.id {
        access = tv(toks, pos);
        pos++;
    }
    let op = "";
    if !isnat && (method && tt(toks, pos) == K.op || prefix_operator(toks, p)) {
        op = tv(toks, pos);
        let why = operator_refused(op);
        if why != "" { derrs += { eid: 0, k: K.err, msg: why, line: tline(toks, pos), col: tcol(toks, pos) } }
    }
    if (!ctor && !is_punct(toks, pos, "(")) {
        if (tt(toks, pos) == K.id || op != "") {
            fname = tv(toks, pos);
            nln = tline(toks, pos);
            ncl = tcol(toks, pos);
            pos = pos + 1;
        } else if (isnat) {
            derrs += expect_err(toks, pos, "a name after 'ndef'");
        } else {
            derrs += expect_err(toks, pos, "a function name or '('");
        };
    } else if (isnat) {
        derrs += expect_err(toks, pos, "a name after 'ndef'");
    };
    let hbad = !method && !ctor && len(derrs) > 0;
    if (is_punct(toks, pos, "(")) {
        pos = pos + 1;
    } else {
        if (!hbad) { derrs += expect_err(toks, pos, "'('"); }
        hbad = true;
    };
    let names: [str] = [];
    let ppos: [long] = [];
    let ptypes: [Type] = [];
    // defs[i]: param i's default value (a literal), `void` when it has none,
    // `optarg` for an optional `name?: T` (none when left out, some(arg) when
    // passed -- rename.y fills both in)
    let defs: [Node] = [];
    if (method) {
        let marker = access == "" ? "" : "#" + access + "#";
        fname = "#method#" + fname + "#" + marker + next_method_id();
        names += tv(toks, p + 2);
        ppos += tline(toks, p + 2) * 65536 + tcol(toks, p + 2);
        ptypes += receiver;
        defs += { eid: 0, k: K.void, line: ln, col: cl };
    };
    let optname = "";
    if (!hbad && !is_punct(toks, pos, ")")) {
        while (true) {
            if (tt(toks, pos) != K.id) {
                derrs += expect_err(toks, pos, "a parameter name");
                hbad = true;
                break;
            } else {
                let nm = tv(toks, pos);
                if (method && nm == names[0]) {
                    derrs += { eid: 0, k: K.err, msg: "parameter '" + nm + "' repeats the method receiver", line: tline(toks, pos), col: tcol(toks, pos) };
                };
                names += nm;
                ppos += tline(toks, pos) * 65536 + tcol(toks, pos);
                pos = pos + 1;  // name
                let isopt = false;
                if (is_op(toks, pos, "?")) {
                    isopt = true;
                    pos = pos + 1;
                    if (!is_punct(toks, pos, ":")) {
                        derrs += { eid: 0, k: K.err, msg: "optional parameter '" + nm + "' needs a type ('" + nm + "?: T')", line: tline(toks, pos), col: tcol(toks, pos) };
                    };
                };
                let pt: Type = { k: K.tnone };
                if (is_punct(toks, pos, ":")) {
                    let tr = parse_type_full(toks, pos + 1);
                    pt = tr.node;
                    pos = tr.pos;
                    let pte = type_err(pt);
                    if (pte.k == K.err) {
                        derrs += pte;
                        pt = { k: K.tnone };
                        hbad = true;
                    }
                };
                let dv: Node = { eid: 0, k: K.void, line: tline(toks, pos), col: tcol(toks, pos) };
                if (is_op(toks, pos, "=")) {
                    // `name = literal`: callers may leave it out; without an
                    // annotation the literal also gives the parameter its type.
                    let dr = parse_unary(toks, pos + 1);
                    pos = dr.pos;
                    let dt = default_type(dr.node);
                    if (dt.k == K.tnone) {
                        derrs += { eid: 0, k: K.err, msg: "default value of parameter '" + nm + "' must be a literal or an enum case", line: tline(toks, pos), col: tcol(toks, pos) };
                    } else {
                        dv = dr.node;
                        if (pt.k == K.tnone) { pt = dt; };
                    };
                    if (isopt) {
                        derrs += { eid: 0, k: K.err, msg: "optional parameter '" + nm + "' cannot have a default (it is none when left out)", line: tline(toks, pos), col: tcol(toks, pos) };
                    };
                };
                if (isopt) {
                    if (pt.k != K.tnone) { pt = topt_of(pt); };
                    dv = { eid: 0, k: K.optarg, line: tline(toks, pos), col: tcol(toks, pos) };
                    optname = nm;
                } else if (optname != "" && dv.k == K.void) {
                    derrs += { eid: 0, k: K.err, msg: "required parameter '" + nm + "' cannot follow optional parameter '" + optname + "' (optional parameters come last)", line: tline(toks, pos), col: tcol(toks, pos) };
                };
                ptypes += pt;
                defs += dv;
                if (is_punct(toks, pos, ",")) {
                    pos = pos + 1;
                } else {
                    break;
                };
            };
        };
    };
    if (is_punct(toks, pos, ")")) {
        pos = pos + 1;
    } else {
        if (!hbad) { derrs += expect_err(toks, pos, "',' or ')'"); }
    };
    if access != "" && defs.some(d => d.k != K.void) {
        derrs += { eid: 0, k: K.err, msg: "property parameters cannot have defaults", line: nln, col: ncl };
    }
    if op != "" {
        if !method { fname = "#method#" + op + "#" + next_method_id() }
        let want = method ? 2 : 1;
        let why = "";
        if len(names) != want { why = method ? "write 'def (a: T) " + op + " (b: T)'" : "write 'def " + op + "(a: T)' for one operand and 'def (a: T) " + op + " (b: T)' for two" }
        else if defs.some(d => d.k != K.void) { why = "an operand is always there, so it has no default" }
        else if op == "~" && method || !method && !(op in ["-", "~"]) { why = "'" + op + "' takes " + (method ? "one operand" : "two operands") }
        if why != "" && len(derrs) == 0 { derrs += { eid: 0, k: K.err, msg: why, line: nln, col: ncl } }
    }
    // optional promises (`noalloc`, ...), before `-> T` or `{`
    let pr = parse_promises(toks, pos);
    let eff = pr.bits;
    pos = pr.pos;
    // optional return type '-> type'
    // The optional return annotation updates the local type and position.
    let ret: Type = { k: K.tnone };
    if (is_op(toks, pos, "->")) {
        let rr = parse_type_full(toks, pos + 1);
        ret = rr.node;
        pos = rr.pos;
        if (ctor) {
            derrs += { eid: 0, k: K.err, msg: "a constructor returns its type implicitly; remove '-> ...'", line: tline(toks, pos - 1), col: tcol(toks, pos - 1) };
            ret = ctor_type;
        } else {
            let rte = type_err(ret);
            if (rte.k == K.err) {
                derrs += rte;
                ret = { k: K.tnone };
            };
        };
        if (tt(toks, pos) == K.id && promise_bit(tv(toks, pos)) != 0) {
            derrs += { eid: 0, k: K.err, msg: "write '" + tv(toks, pos) + "' before '->'", line: tline(toks, pos), col: tcol(toks, pos) };
            let extra = parse_promises(toks, pos);
            eff = eff | extra.bits;
            pos = extra.pos;
        };
    } else if (ctor) {
        ret = ctor_type;
    };
    if (isnat) {
        // `= "label"` names the assembly entry point; leave it out and the
        // declared name gives `y_<name>`.
        let label = "y_" + fname;
        if (is_op(toks, pos, "=")) {
            let lr = parse_expr(toks, pos + 1);
            pos = lr.pos;
            if (lr.node.k == K.str) {
                let slit = lr.node as Leaf;
                label = slit.v;
            } else {
                derrs += { eid: 0, k: K.err, msg: "the label after '=' must be a string", line: tline(toks, pos), col: tcol(toks, pos) };
            };
        };
        // no body: the declaration ends at the ';', which the statement loop
        // consumes like any other statement's
        if (!is_punct(toks, pos, ";")) {
            derrs += expect_err(toks, pos, "';' after a ndef declaration");
        };
        // the body holds only the header's errors, if any: a native has none
        // of its own, and the checker reads them so they are reported once
        let bnode: Block = { eid: 0, k: K.block, stmts: derrs, line: ln, col: cl };
        let func: Func = { eid: 0, k: K.func, params: names, ptypes: ptypes, ret: ret, body: bnode, line: ln, col: cl, defs: defs, label: label, ppos: ppos, arrow: false, eff: eff };
        res({ eid: 0, k: K.decl, kind: "native", name: fname, typ: { k: K.tnone }, v: func, line: ln, col: cl, nline: nln, ncol: ncl }, pos)
    } else {
        let saved_loops = ploop_names;
        let no_loops: [str] = [];
        ploop_names = no_loops;
        let end = plan != none && !len(derrs) && fname != "" ? body_end(toks, pos) : -1;
        let body = if end >= 0 {
            plan!.spans += { index: -1, open: pos, end };
            // Temporary handle, consumed before expression numbering.
            res({ eid: -len(plan!.spans), k: K.block, stmts: [], line: tline(toks, pos), col: tcol(toks, pos) }, end)
        } else { parse_block(toks, pos) };
        ploop_names = saved_loops;
        let bnode = body.node as Block;
        if (len(derrs) > 0) {
            let bst: [Node] = bnode.stmts;
            let nst: [Node] = [];
            nst += derrs;
            nst += bst;
            bnode = { eid: 0, k: K.block, stmts: nst, line: bnode.line, col: bnode.col };
        };
        let func: Func = { eid: 0, k: K.func, params: names, ptypes: ptypes, ret: ret, body: bnode, line: ln, col: cl, defs: defs, label: "", ppos: ppos, arrow: false, eff: eff };
        if (fname == "") {
            res(func, body.pos)
        } else {
            res({ eid: 0, k: K.decl, kind: "def", name: fname, typ: { k: K.tnone }, v: func, line: ln, col: cl, nline: nln, ncol: ncl }, body.pos)
        }
    }
};

// ── block { stmt; stmt; ... } ────────────────────────────────────────────

def parse_block(toks: [Tok], p: long) -> Parsed {
    nest++;
    if (nest > MAX_NEST) { too_deep("a statement", tline(toks, p), tcol(toks, p)); };
    let r = parse_block_go(toks, p);
    nest--;
    r
};

def parse_block_go(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if (!is_punct(toks, p, "{")) {
        // A body was required here (if/while/for/def). Nothing is consumed:
        // the stray token is parsed by whatever comes next.
        let one: [Node] = [];
        one += expect_err(toks, p, "'{'");
        return res({ eid: 0, k: K.block, stmts: one, line: ln, col: cl }, p);
    };
    let pos = p + 1;  // skip '{'
    let stmts: [Node] = [];
    let go = true;
    // A block whose last statement ends in `;` is void: `{ f(); }` computes
    // nothing, `{ f() }` is f's value. A trailing `return x;` (or a branch
    // that always returns) keeps its meaning -- control never gets past it.
    let last_semi = false;
    while (go) {
        if (is_punct(toks, pos, "}")) {
            go = false;
        } else if (tt(toks, pos) == K.eof) {
            stmts += { eid: 0, k: K.err, msg: "unclosed '{' (no matching '}' before end of input)", line: ln, col: cl };
            go = false;
        } else {
            let s = parse_stmt(toks, pos);
            take_before(stmts);
            stmts += s.node;
            last_semi = is_punct(toks, s.pos, ";");
            pos = stmt_end(toks, pos, s.pos, s.node, stmts);
        };
    };
    if (last_semi && !stmt_diverges(stmts[len(stmts) - 1])) {
        stmts += { eid: 0, k: K.void, line: tline(toks, pos), col: tcol(toks, pos) };
    }
    res({ eid: 0, k: K.block, stmts: stmts, line: ln, col: cl }, skip_close(toks, pos, "}"))
};

// Expression parsing has first claim on else, calls, indexing, casts and
// operators. Only consider a line break once a statement is complete.
// Only at statement start, and only before an expression on this line.
// A tight call, index or postfix unwrap still belongs to a name `fail`.
// Like the two spellings of `?`, spacing distinguishes `fail -1` from
// subtraction (`fail - 1` or `fail-1`). The formatter preserves this.
def contextual_value(toks: [Tok], p: long, word: str) -> bool {
    decl_scan.scan_contextual_value(toks, p, word)
}

def stmt_starts(t: Tok) -> bool {
    decl_scan.scan_stmt_starts(t)
}

def stmt_end(toks: [Tok], start: long, pos: long, sn: Node, stmts: [Node]) -> long {
    if (is_punct(toks, pos, ";")) {
        pos + 1
    } else if (is_punct(toks, pos, "}") || tt(toks, pos) == K.eof) {
        pos
    } else if (pos > start && (is_punct(toks, pos - 1, "}") ||
        (sn.k != K.err && toks[pos].newline && stmt_starts(toks[pos])))) {
        pos
    } else {
        if (sn.k != K.err) { stmts += expect_err(toks, pos, "';'"); }
        skip_close(toks, sync_stmt(toks, pos), ";")
    }
};

// Does control never continue past this statement? `return`, and an
// if/else (or block) whose every path ends in one.
def stmt_diverges(s: Node) -> bool {
    let k: long = s.k;
    if (k == K.ret) { true }
    else if (k == K.block) {
        let block = s as Block;
        block_diverges(block.stmts)
    }
    else if (k == K.kw_if) {
        let branch = s as If;
        if_diverges(branch)
    }
    else { false }
};

def block_diverges(stmts: [Node]) -> bool {
    if (len(stmts) == 0) { false } else { stmt_diverges(stmts[len(stmts) - 1]) }
};

def if_diverges(s: If) -> bool {
    if (s.has_else) { stmt_diverges(s.then) && stmt_diverges(s.els) } else { false }
};

// ── statements ───────────────────────────────────────────────────────────

def parse_defer(toks: [Tok], p: long, clause: bool) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let pos = p + 1;
    if (is_punct(toks, pos, ";") || is_punct(toks, pos, "}") || tt(toks, pos) == K.eof) {
        return res(expect_err(toks, pos, "a call or block after 'defer'"), pos);
    };
    let block = is_punct(toks, pos, "{");
    let body = block ? parse_block(toks, pos) : parse_expr(toks, pos);
    if (clause) {
        return res({ eid: 0, k: K.err, msg: "'defer' belongs in a block, not a for clause", line: ln, col: cl }, body.pos);
    };
    if (body.node.k == K.err) { return body; };
    if (!block && body.node.k != K.call) {
        return res({ eid: 0, k: K.err, msg: "'defer' needs a call or a block", line: ln, col: cl }, body.pos);
    };
    let checked = cleanup.cleanup_jump(body.node, len(ploop_names), 0);
    if (checked.k == K.err) { return res(checked, body.pos); };
    res({ eid: 0, k: K.un, op: "defer", e: checked, line: ln, col: cl }, body.pos)
};


// Only the worker's user unit is parsed in this mode. Generators, std units
// and normal compilation keep the standalone, process-terminating assertion.
let parsing_tests = false;
let checking_tests = false;
let scope_cursor = 0;
def test_mode(on: bool) -> void {
    parsing_tests = on;
    scope_cursor = 0
}
def test_check_mode(on: bool) -> void {
    checking_tests = on
}

def worker_call(key: str, args: [Node], ln: long, cl: long) -> Node {
    let callee: Node = { eid: 0, k: K.dot, obj: node_id("YTestRuntime", ln, cl), key, line: ln, col: cl, nline: ln, ncol: cl };
    mk_call(callee, args, ln, cl)
}

def scope_call(id: str, body: Block, ln: long, cl: long) -> Node {
    let name: Node = { eid: 0, k: K.str, v: id, line: ln, col: cl };
    let action = block_func(body, ln, cl) as Func;
    action.ret = { k: K.tvoid };
    worker_call("worker_scope", [name, action], ln, cl)
}

def parse_scope(toks: [Tok], p: long) -> Parsed {
    if scope_cursor >= len(tests.worker_ids) {
        return res(expect_err(toks, p, "a statically declared test scope"), p + 1)
    }
    let id = tests.worker_ids[scope_cursor];
    scope_cursor++;
    let body = parse_block(toks, p + (is_punct(toks, p + 1, "{") ? 1 : 2));
    res(scope_call(id, body.node as Block, toks[p].line, toks[p].col), body.pos)
}

// Editor check mode: check test scopes in isolation without requiring the test worker runtime.
def parse_check_scope(toks: [Tok], p: long) -> Parsed {
    let ln = toks[p].line;
    let cl = toks[p].col;
    let body = parse_block(toks, p + (is_punct(toks, p + 1, "{") ? 1 : 2));
    let action = block_func(body.node as Block, ln, cl) as Func;
    action.ret = { k: K.tvoid };
    res(mk_call(action, [], ln, cl), body.pos)
}

// A literal's value is already known. Give the checker the original literal
// (important for narrow numbers and nominal types) and the reporter text,
// not another executable copy of the literal.
def assertion_literal(n: Node) -> str? {
    if n.k == K.num || n.k == K.str || n.k == K.bool || n.k == K.bignum { return some((n as Leaf).v) }
    // The sign is a separate node. Extracting -1 into a temporary would
    // give it type long before the comparison can supply float, i8, etc.
    if n.k == K.un {
        let u = n as Un;
        if u.op == "-" && u.e.k in [K.num, K.bignum] { return some("-" + (u.e as Leaf).v) }
    }
    if is_id_named(n, "none") { return some("none") }
    if n.k == K.array || n.k == K.rec {
        let items = n.k == K.array ? (n as ArrLit).elems : (n as RecLit).vals;
        let parts: [str] = [];
        for i in 0..len(items) {
            let text = assertion_literal(items[i]);
            if text == none { return none }
            let key = n.k == K.rec ? (n as RecLit).keys[i] + ": " : "";
            parts += key + text!
        }
        let content = join(parts, ", ");
        return some(n.k == K.array ? "[" + content + "]" : "{" + content + "}")
    }
    none
}

def assertion_operand(stmts: [Node], values: [Node], n: Node, name: str) -> Node {
    if let some(text) = assertion_literal(n) {
        values += { eid: 0, k: K.str, v: text, line: n.line, col: n.col };
        return n
    }
    stmts += let_node(name, n, n.line, n.col);
    values += str_cast(node_id(name, n.line, n.col), n.line, n.col);
    node_id(name, n.line, n.col)
}

// Keep the comparison itself in Y (including user operators). Only eager
// comparisons get temporaries: extracting &&, || or ?? operands would force
// evaluation of the right side. Leave context-dependent literals in place.
def worker_assert(cond: Node, args: [Node], ln: long, cl: long) -> Node {
    let stmts = [worker_call("worker_check", [], ln, cl)];
    if cond.k == K.bin {
        let b = cond as Bin;
        if b.op in ["==", "!=", "<", ">", "<=", ">="] {
            let values: [Node] = [];
            b.l = assertion_operand(stmts, values, b.l, "$actual");
            b.r = assertion_operand(stmts, values, b.r, "$expected");
            args += worker_call("worker_diff", values, ln, cl)
        }
    }
    let message = (mk_call(node_id("#assert.eprintln", ln, cl), args, ln, cl) as Call).args[0];
    let ok: Block = { eid: 0, k: K.block, stmts: [], line: ln, col: cl };
    let bad = block1(worker_call("worker_failure", [message], ln, cl), ln, cl);
    stmts += { eid: 0, k: K.kw_if, cond, then: ok, els: bad, has_else: true, line: ln, col: cl };
    { eid: 0, k: K.block, stmts, line: ln, col: cl }
}

// No source token has this column. Only the generated diagnostic literal
// carries it; the condition, optional message and report keep their sites.
// This survives checked-body replay without reserving any user string.
const ASSERT_SOURCE_COL = -1;
def parse_assert(toks: [Tok], p: long) -> Parsed {
    let site = toks[p];
    let ln = site.line;
    let cl = site.col;
    let cond = parse_expr(toks, p + 1);
    if cond.node.k == K.err { return cond }
    let pos = cond.pos;
    let end = toks[tclamp(toks, pos - 1)].end;
    let text = import_location(ln) + ":" + cl as str + ": assertion failed";
    if site.off >= 0 && end > site.off && end <= len(parse_source) {
        text += "\n  " + parse_source[site.off:end]
    }
    let args: [Node] = [{ eid: 0, k: K.str, v: text, line: ln, col: parsing_tests ? cl : ASSERT_SOURCE_COL }];
    if is_punct(toks, pos, ",") {
        let msg = parse_expr(toks, pos + 1);
        if msg.node.k == K.err { return msg }
        args += { eid: 0, k: K.str, v: "\n  ", line: ln, col: cl };
        args += msg.node;
        pos = msg.pos
    }
    if parsing_tests { return res(worker_assert(cond.node, args, ln, cl), pos) }
    // Use ordinary conditional semantics, including short circuiting. Neither
    // the condition nor any of its operands is replayed for the diagnostic.
    let report = mk_call(node_id("#assert.eprintln", ln, cl), args, ln, cl);
    let code: Node = { eid: 0, k: K.num, v: "1", line: ln, col: cl };
    let stop = mk_call(node_id("#assert.exit", ln, cl), [code], ln, cl);
    let ok: Block = { eid: 0, k: K.block, stmts: [], line: ln, col: cl };
    let bad: Block = { eid: 0, k: K.block, stmts: [report, stop], line: ln, col: cl };
    res({ eid: 0, k: K.kw_if, cond: cond.node, then: ok, els: bad, has_else: true, line: ln, col: cl }, pos)
}

def parse_stmt(toks: [Tok], p: long, clause: bool = false, plan?: BodyPlan) -> Parsed {
    if (parsing_tests || checking_tests) && tt(toks, p) == K.id && tv(toks, p) == "test" &&
        (is_punct(toks, p + 1, "{") || (tt(toks, p + 1) == K.id && is_punct(toks, p + 2, "{"))) {
        if parsing_tests { parse_scope(toks, p) } else { parse_check_scope(toks, p) }
    }
    else if (is_kw(toks, p, "defer")) { parse_defer(toks, p, clause) }
    else if (is_punct(toks, p, ";")) {
        // An empty statement; the caller steps over the `;`.
        res({ eid: 0, k: K.void, line: tline(toks, p), col: tcol(toks, p) }, p)
    }
    else if tt(toks, p) == K.id && tv(toks, p) == "cabi" && tt(toks, p + 1) == K.str {
        res({ eid: 0, k: K.err, msg: "cabi def must be at the top level", line: tline(toks, p), col: tcol(toks, p) }, p + 2)
    }
    else if (target_is_kernel() && tt(toks, p) == K.id && tv(toks, p) == "irq" && tt(toks, p + 1) == K.num) { parse_irq_def(toks, p) }
    else if (is_kw(toks, p, "let")) { parse_decl(toks, p) }
    else if (is_kw(toks, p, "const")) { parse_decl(toks, p) }
    else if (tv(toks, p) == "distinct" && is_typedef_start(toks, p + 1)) {
        let parsed = parse_typedef(toks, p + 1);
        if (parsed.node.k == K.err) { return parsed; };
        let td = parsed.node as TypeDef;
        res({ eid: 0, k: K.typedef, name: td.name, typ: { k: K.tdistinct, of: td.typ }, line: td.line, col: td.col }, parsed.pos)
    }
    else if (is_typedef_start(toks, p)) { parse_typedef(toks, p) }
    else if (is_kw(toks, p, "def") && (tt(toks, p + 1) == K.id || method_start(toks, p) || prefix_operator(toks, p))) {
        // Only a completed body ends a declaration. With a malformed header
        // the parser may have consumed no body: keep expression recovery so
        // a postfix chain is consumed before looking for a separator.
        let decl = if let some(b) = plan { parse_func(toks, p, false, b) } else { parse_func(toks, p, false) };
        if (is_punct(toks, decl.pos - 1, "}")) { decl }
        else { parse_postfix_tail(toks, decl.node, decl.pos) }
    }
    else if (tt(toks, p) == K.id && tv(toks, p) == "convert" && conversion_decl_start(toks, p)) { parse_conversion_decl(toks, p) }
    else if (tt(toks, p) == K.id && tv(toks, p) == "native" && is_kw(toks, p + 1, "def")) {
        // `native def` was the spelling until it became one keyword. `native`
        // is an ordinary identifier now, so without this the error is
        // "undefined variable 'native'" followed by "expected ';', got 'def'"
        // -- two errors that never mention the spelling that works.
        let bad: Node = { eid: 0, k: K.err, msg: "'native def' is 'ndef' now: write 'ndef name(...) -> T;'", line: tline(toks, p), col: tcol(toks, p) };
        res(bad, p + 2)
    }
    else if (is_kw(toks, p, "ndef")) {
        // `ndef name(...) -> T [= "label"];` — a declaration with no
        // body. parse_stmt sees it wherever it appears; the checker is what
        // insists on the top level (a nested one has no assembly to land in).
        parse_func(toks, p, true)
    }
    else if (tt(toks, p) == K.id && (tv(toks, p) == "region" || tv(toks, p) == "heap") && is_punct(toks, p + 1, "{")) {
        let ln = tline(toks, p);
        let cl = tcol(toks, p);
        let body = parse_block(toks, p + 1);
        let args: [Node] = [body.node];
        res({ eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: tv(toks, p) + "$", line: ln, col: cl }, args: args, names: no_arg_names, order: no_arg_order, line: ln, col: cl }, body.pos)
    }
    else if (is_kw(toks, p, "break") || is_kw(toks, p, "continue")) {
        let kind = 0;
        kind = is_kw(toks, p, "break") ? K.kw_break : K.kw_continue;
        let label = "";
        let pos = p + 1;
        if (tt(toks, pos) == K.id) {
            label = tv(toks, pos);
            pos = pos + 1;
        };
        label = loop_resolve(label);
        res({ eid: 0, k: kind, v: label, line: tline(toks, p), col: tcol(toks, p) }, pos)
    }
    else if contextual_value(toks, p, "assert") { parse_assert(toks, p) }
    // Contextual, so existing calls to fail(...) and variables named fail
    // keep their meaning. A failure is a return for flow and cleanup.
    else if contextual_value(toks, p, "fail") {
        let e = parse_expr(toks, p + 1);
        let ln = tline(toks, p);
        let cl = tcol(toks, p);
        let value: Node = { eid: 0, k: K.un, op: "fail", e: e.node, line: ln, col: cl };
        res({ eid: 0, k: K.ret, e: value, line: ln, col: cl }, e.pos)
    }
    else if (is_kw(toks, p, "return")) {
        // A return value can start on the next line. Only a statement
        // that cannot be a value makes this an unambiguous bare return.
        let next = toks[tclamp(toks, p + 1)];
        let bare = next.newline && ((next.t == K.kw &&
            next.v in ["let", "const", "ndef", "return", "defer", "break", "continue"]) ||
            is_typedef_start(toks, p + 1));
        if (bare || is_punct(toks, p + 1, ";") || is_punct(toks, p + 1, "}") || next.t == K.eof) {
            res({ eid: 0, k: K.ret, e: { eid: 0, k: K.void, line: tline(toks, p), col: tcol(toks, p) }, line: tline(toks, p), col: tcol(toks, p) }, p + 1)
        } else {
            let e = parse_expr(toks, p + 1);
            res({ eid: 0, k: K.ret, e: e.node, line: tline(toks, p), col: tcol(toks, p) }, e.pos)
        }
    } else {
        let e = parse_expr(toks, p);
        if (is_op(toks, e.pos, "=")) {
            parse_stmt_assign(toks, p, e.node, e.pos)
        } else if (is_compound_assign(toks, e.pos)) {
            parse_stmt_opassign(toks, p, e.node, e.pos)
        } else {
            e
        }
    }
};

// `convert` is still a legal function, array or variable name. In an
// ambiguous expression like `convert(x) to T`, require the `=` as well.
def conversion_decl_start(toks: [Tok], p: long) -> bool {
    if (tt(toks, p + 1) == K.id && !(tv(toks, p + 1) in ["as", "to"])) { return true; };
    decl_scan.scan_conversion_eq(toks, p) >= 0
};

// A registration has no binding of its own. Its two children are a
// reference to the def and the required signature (S) -> T?.
def parse_conversion_decl(toks: [Tok], p: long) -> Parsed {
    let src = parse_type_full(toks, p + 1);
    let bad = type_err(src.node);
    if (bad.k == K.err) { return res(bad, sync_stmt(toks, src.pos)); };
    if (tt(toks, src.pos) != K.id || tv(toks, src.pos) != "to") {
        return res(expect_err(toks, src.pos, "'to' after conversion source"), sync_stmt(toks, src.pos));
    };
    let dst = parse_type_full(toks, src.pos + 1);
    bad = type_err(dst.node);
    if (bad.k == K.err) { return res(bad, sync_stmt(toks, dst.pos)); };
    if (!is_op(toks, dst.pos, "=")) {
        return res(expect_err(toks, dst.pos, "'=' after conversion target"), sync_stmt(toks, dst.pos));
    };
    let at = dst.pos + 1;
    if (tt(toks, at) != K.id) {
        return res(expect_err(toks, at, "a converter def name"), sync_stmt(toks, at));
    };
    let fn: Node = { eid: 0, k: K.id, v: tv(toks, at), line: tline(toks, at), col: tcol(toks, at) };
    let sig: TFunc = { k: K.tfunc, args: [src.node], ret: topt_of(dst.node), eff: 0 };
    res({ eid: 0, k: K.convdef, e: fn, typ: sig, line: tline(toks, p), col: tcol(toks, p) }, at + 1)
};

// `type Name = T;` -- a type alias (`type` is a keyword only here, so it
// stays usable as an ordinary name everywhere else).
def is_typedef_start(toks: [Tok], p: long) -> bool {
    tt(toks, p) == K.id && tv(toks, p) == "type" && tt(toks, p + 1) == K.id && is_op(toks, p + 2, "=")
};

def parse_typedef(toks: [Tok], p: long) -> Parsed {
    let r = parse_type_full(toks, p + 3);
    let te = type_err(r.node);
    if (te.k == K.err) {
        res(te, sync_stmt(toks, r.pos))
    } else {
        res({ eid: 0, k: K.typedef, name: tv(toks, p + 1), typ: r.node, line: tline(toks, p), col: tcol(toks, p) }, r.pos)
    }
};

// `x op= e`. The target keeps its expression form — a[f()] += 1 evaluates
// f() once. Array targets reinterpret `+=` (push/append) and `*=` (prepend
// an element) in the emitter; everywhere else `*=` is multiply-assign.
def is_compound_assign(toks: [Tok], p: long) -> bool {
    if (is_op(toks, p, "+=")) { true }
    else if (is_op(toks, p, "-=")) { true }
    else if (is_op(toks, p, "*=")) { true }
    else if (is_op(toks, p, "/=")) { true }
    else if (is_op(toks, p, "%=")) { true }
    else if (is_op(toks, p, "&=")) { true }
    else if (is_op(toks, p, "|=")) { true }
    else if (is_op(toks, p, "^=")) { true }
    else if (is_op(toks, p, "<<=")) { true }
    else if (is_op(toks, p, ">>=")) { true }
    else { is_op(toks, p, ">>>=") }
};

def parse_stmt_opassign(toks: [Tok], p: long, tgt: Node, epos: long) -> Parsed {
    let op = tv(toks, epos);
    let rhs = parse_expr(toks, epos + 1);
    // Every compound op is `X=`, so the binary op is all but its last
    // character (`>>>=` is `>>>`).
    res({ eid: 0, k: K.opassign, op: (op[0:len(op) - 1]), tgt: tgt, v: rhs.node, line: tline(toks, epos), col: tcol(toks, epos) }, rhs.pos)
};

// Parse the value once, then construct the assignment for the target's shape.
def parse_stmt_assign(toks: [Tok], p: long, tgt: Node, epos: long) -> Parsed {
    let rhs = parse_expr(toks, epos + 1);
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if (tgt.k == K.index) {
        let index = tgt as Index;
        return res({eid: 0, k: K.idxassign, arr: index.arr, idx: index.idx, v: rhs.node, line: ln, col: cl}, rhs.pos);
    } else if (tgt.k == K.dot) {
        let dot = tgt as Dot;
        return res({eid: 0, k: K.dotassign, obj: dot.obj, key: dot.key, v: rhs.node, line: ln, col: cl, nline: dot.nline, ncol: dot.ncol}, rhs.pos);
    } else if (tgt.k == K.deref) {
        let ptr = tgt as Wrap;
        return res({eid: 0, k: K.store, p: ptr.e, v: rhs.node, line: ln, col: cl}, rhs.pos);
    } else if (tgt.k == K.slice) {
        let slice = tgt as Slice;
        return res({eid: 0, k: K.sliceassign, arr: slice.arr, lo: slice.lo, hi: slice.hi, v: rhs.node, line: ln, col: cl}, rhs.pos);
    } else if (tgt.k == K.id) {
        let id = tgt as Leaf;
        return res({eid: 0, k: K.assign, name: id.v, v: rhs.node, line: ln, col: cl}, rhs.pos);
    } else if (tgt.k == K.err) { return res(tgt, rhs.pos); };
    res({eid: 0, k: K.err, msg: "cannot assign to this expression", line: ln, col: cl}, rhs.pos)
};

// The statements before the one parse_stmt returns, from a `let` that binds
// several names. The block around them takes them.
let before_stmt: [Node] = [];
def take_before(stmts: [Node]) -> void {
    if len(before_stmt) == 0 { return }
    stmts += before_stmt;
    before_stmt = []
}

def starts_pattern(toks: [Tok], p: long) -> bool {
    if is_punct(toks, p, "(") || is_punct(toks, p, "{") { return true }
    tt(toks, p) == K.id && !toks[tclamp(toks, p + 1)].newline
        && (tt(toks, p + 1) == K.id || is_op(toks, p + 1, ".") || is_punct(toks, p + 1, "(") || is_punct(toks, p + 1, "{"))
}

// `let (a, b) = pair`, `let { x, y: z } = point`, and with an `else` that
// leaves, `let some(v) = option else { return }`. types.y check_let_pattern
// says which of the two a pattern needs.
def parse_let_pattern(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let tmp = "$d" + ln as str + "_" + cl as str;
    let pr = parse_pattern(toks, p + 1, node_id(tmp, tline(toks, p + 1), tcol(toks, p + 1)), true);
    let pos = pr.pos;
    let typ: Type = { k: K.tnone };
    if is_punct(toks, pos, ":") {
        let written = parse_type_full(toks, pos + 1);
        typ = written.node;
        pos = written.pos;
        let bad = type_err(typ);
        if bad.k == K.err { return res(bad, sync_stmt(toks, pos)) }
    }
    if !is_op(toks, pos, "=") {
        for b in pr.binds { if b.k == K.err { return res(b, sync_stmt(toks, pos)) } }
        return res(expect_err(toks, pos, "'='"), sync_stmt(toks, pos))
    }
    let e = parse_expr(toks, pos + 1);
    pos = e.pos;
    let missed: Node = { eid: 0, k: K.matchend, e: node_id(tmp, ln, cl), line: tline(toks, p + 1), col: tcol(toks, p + 1) };
    let or: Node = block1(missed, ln, cl);
    let has_else = is_kw(toks, pos, "else");
    if has_else {
        let leave = parse_block(toks, pos + 1);
        or = leave.node;
        pos = leave.pos
    }
    let out: [Node] = [{ ...let_node(tmp, e.node, ln, cl), typ }];
    let nothing: [Node] = [];
    let always: Node = { eid: 0, k: K.bool, v: "true", line: ln, col: cl };
    out += { eid: 0, k: K.kw_if, cond: pr.wild ? always : pr.test, then: { eid: 0, k: K.block, stmts: nothing, line: ln, col: cl }, els: or, has_else: true, line: ln, col: cl };
    for b in pr.binds {
        if b.k == K.decl { (b as Decl).kind = tv(toks, p) }
        out += b
    }
    let last = out[len(out) - 1];
    out.remove(len(out) - 1);
    before_stmt = out;
    res(last, pos)
}

def parse_decl(toks: [Tok], p: long) -> Parsed {
    let kind = tv(toks, p);
    let name = tv(toks, p + 1);
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    // The NAME's position, which is not the keyword's. A diagnostic wants the
    // keyword -- that is where the reader looks -- but a go-to-definition or a
    // highlight wants the name, and `line`/`col` cannot be both. So the name's
    // is carried alongside rather than instead.
    let nln = tline(toks, p + 1);
    let ncl = tcol(toks, p + 1);
    if starts_pattern(toks, p + 1) { return parse_let_pattern(toks, p) }
    if (tt(toks, p + 1) != K.id) {
        return res(expect_err(toks, p + 1, "a name after '" + kind + "'"), sync_stmt(toks, p + 1));
    };
    let pos = p + 2;
    // optional ': type' (kept as a type node for the static checker)
    // The optional annotation updates the local type and position.
    let typ: Type = { k: K.tnone };
    if (is_punct(toks, pos, ":")) {
        let tr = parse_type_full(toks, pos + 1);
        typ = tr.node;
        pos = tr.pos;
        let te = type_err(typ);
        if (te.k == K.err) {
            // The name stays bound (untyped), so its later uses do not
            // pile up "undefined" errors behind this one.
            return res({ eid: 0, k: K.decl, kind: kind, name: name, typ: { k: K.tnone }, v: te, line: ln, col: cl, nline: nln, ncol: ncl }, sync_stmt(toks, pos));
        };
    };
    if (!is_op(toks, pos, "=")) {
        return res({ eid: 0, k: K.decl, kind: kind, name: name, typ: { k: K.tnone }, v: expect_err(toks, pos, "'='"), line: ln, col: cl, nline: nln, ncol: ncl }, sync_stmt(toks, pos));
    };
    let e = parse_expr(toks, pos + 1);
    res({ eid: 0, k: K.decl, kind: kind, name: name, typ: typ, v: e.node, line: ln, col: cl, nline: nln, ncol: ncl }, e.pos)
};

// Past a broken statement: to the next `;` or the `}` closing the
// enclosing block (neither consumed), or the end of input, stepping over
// bracketed groups -- so one mistake is one error, not a cascade.
def sync_stmt(toks: [Tok], p: long) -> long {
    let pos = p;
    let depth = 0;
    while (true) {
        let t = tt(toks, pos);
        if (t == K.eof) {
            break;
        } else if (t == K.punct) {
            let v = tv(toks, pos);
            if (depth == 0 && (v == ";" || v == "}")) {
                break;
            } else {
                if (index_of("([{", v) >= 0) {
                    depth++;
                } else if (index_of(")]}", v) >= 0) {
                    if (depth > 0) { depth--; }
                }
                pos = pos + 1;
            }
        } else {
            pos = pos + 1;
        };
    };
    pos
};

// ── control flow ─────────────────────────────────────────────────────────

def parse_if(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    // `if let` is its own form, not an `if` whose condition starts with a
    // keyword: `let` is a whole word, so nothing else can reach here.
    if (is_kw(toks, p + 1, "let")) { return parse_if_let(toks, p) };
    let cond = parse_headed(toks, p + 1);
    let then_b = parse_block(toks, cond.pos);
    let pos = then_b.pos;
    let else_b: Node = { eid: 0, k: K.void, line: ln, col: cl };
    let has_else = false;
    // The optional else branch updates the AST bookkeeping.
    if (is_kw(toks, pos, "else")) {
        if (is_kw(toks, pos + 1, "if")) {
            nest++;
            if (nest > MAX_NEST * 2) { too_deep("a statement", tline(toks, pos + 1), tcol(toks, pos + 1)); };
            let ei = parse_if(toks, pos + 1);
            nest--;
            else_b = ei.node;
            pos = ei.pos;
        } else {
            let eb = parse_block(toks, pos + 1);
            else_b = eb.node;
            pos = eb.pos;
        };
        has_else = true;
    };
    res({ eid: 0, k: K.kw_if, cond: cond.node, then: then_b.node, els: else_b, has_else: has_else, line: ln, col: cl }, pos)
};

def parse_if_let(toks: [Tok], p: long) -> Parsed {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let tmp = "$l" + ln as str + "_" + cl as str;
    let pr = parse_pattern(toks, p + 2, node_id(tmp, ln, cl), false);
    let pos = pr.pos;
    if (!is_op(toks, pos, "=")) {
        return res({ eid: 0, k: K.err, msg: "expected '=' after the pattern of 'if let', got '" + tv(toks, pos) + "'", line: tline(toks, pos), col: tcol(toks, pos) }, pos);
    };
    let subj = parse_headed(toks, pos + 1);
    let then_b = parse_block(toks, subj.pos);
    pos = then_b.pos;
    let else_b: Node = { eid: 0, k: K.void, line: ln, col: cl };
    let has_else = false;
    if (is_kw(toks, pos, "else")) {
        if (is_kw(toks, pos + 1, "if")) {
            nest++;
            if (nest > MAX_NEST * 2) { too_deep("a statement", tline(toks, pos + 1), tcol(toks, pos + 1)); };
            let eb = parse_if(toks, pos + 1);
            nest--;
            else_b = eb.node;
            pos = eb.pos;
        } else {
            let eb = parse_block(toks, pos + 1);
            else_b = eb.node;
            pos = eb.pos;
        };
        has_else = true;
    };
    let stmts: [Node] = [let_node(tmp, subj.node, ln, cl)];
    let then = pattern_body(pr, then_b.node, ln, cl);
    if (pr.wild) {
        // The pattern always matches, so there is no test to make. The subject
        // is still read (it may compute something), and an else can never run.
        stmts += then;
    } else {
        stmts += { eid: 0, k: K.kw_if, cond: pr.test, then, els: else_b, has_else: has_else, line: ln, col: cl };
    };
    res({ eid: 0, k: K.block, stmts: stmts, line: ln, col: cl }, pos)
};

def parse_while(toks: [Tok], p: long) -> Parsed {
    let cond = parse_headed(toks, p + 1);
    loop_push("");
    let body = parse_block(toks, cond.pos);
    loop_pop();
    res({ eid: 0, k: K.kw_while, cond: cond.node, body: body.node, line: tline(toks, p), col: tcol(toks, p) }, body.pos)
};

def parse_foreach(toks: [Tok], p: long) -> Parsed {
    // foreach ( x in iterable ) { body }
    if (!is_punct(toks, p + 1, "(")) {
        return res(expect_err(toks, p + 1, "'(' after 'foreach'"), sync_stmt(toks, p + 1));
    };
    if (tt(toks, p + 2) != K.id) {
        return res(expect_err(toks, p + 2, "a loop variable name"), sync_stmt(toks, p + 1));
    };
    if (!is_kw(toks, p + 3, "in")) {
        return res(expect_err(toks, p + 3, "'in'"), sync_stmt(toks, p + 1));
    };
    let name = tv(toks, p + 2);
    let it = parse_expr(toks, p + 4);  // skip 'foreach' '(' name 'in'
    if (!is_punct(toks, it.pos, ")")) {
        return res(expect_err(toks, it.pos, "')'"), sync_stmt(toks, p + 1));
    };
    loop_push(name);
    let body = parse_block(toks, it.pos + 1);  // skip ')'
    loop_pop();
    res({ eid: 0, k: K.kw_foreach, name: name, other: "", iter: it.node, body: body.node, line: tline(toks, p), col: tcol(toks, p) }, body.pos)
};

// `for i, x in xs`: each index with its element, or each key of a map with its
// value. types.y picks which.
def parse_for_pair(toks: [Tok], p: long) -> Parsed {
    let name = tv(toks, p + 1);
    if tt(toks, p + 3) != K.id { return res(expect_err(toks, p + 3, "a second loop variable name"), sync_stmt(toks, p + 1)) }
    if !is_kw(toks, p + 4, "in") { return res(expect_err(toks, p + 4, "'in'"), sync_stmt(toks, p + 1)) }
    let iter = parse_headed(toks, p + 5);
    if iter.node.k == K.err { return iter }
    if is_op(toks, iter.pos, "..") {
        let rest = parse_block(toks, parse_headed(toks, iter.pos + 1).pos);
        return res({ eid: 0, k: K.err, msg: "a range gives one value at a time: 'for " + name + " in a..b'", line: tline(toks, p + 3), col: tcol(toks, p + 3) }, rest.pos)
    }
    loop_push(name);
    let body = parse_block(toks, iter.pos);
    loop_pop();
    // the second name's place, for messages about it
    let at = tline(toks, p + 3) * 65536 + tcol(toks, p + 3);
    res({ eid: 0, k: K.kw_foreach, name, other: tv(toks, p + 3) + "@" + at as str, iter: iter.node, body: body.node, line: tline(toks, p), col: tcol(toks, p) }, body.pos)
}

def parse_for_or_range(toks: [Tok], p: long) -> Parsed {
    // Range, collection, or C-style loop.
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    if tt(toks, p + 1) == K.id && is_punct(toks, p + 2, ",") { return parse_for_pair(toks, p) }
    if (is_kw(toks, p + 2, "in")) {
        if (tt(toks, p + 1) != K.id) {
            return res(expect_err(toks, p + 1, "a loop variable name"), sync_stmt(toks, p + 1));
        };
        let name = tv(toks, p + 1);
        let lo = parse_headed(toks, p + 3);
        if (!is_op(toks, lo.pos, "..")) {
            if (lo.node.k == K.err) { return lo; };
            loop_push(name);
            let body = parse_block(toks, lo.pos);
            loop_pop();
            return res({ eid: 0, k: K.kw_foreach, name: name, other: "", iter: lo.node, body: body.node, line: ln, col: cl }, body.pos);
        };
        let hi = parse_headed(toks, lo.pos + 1);
        loop_push(name);
        let body = parse_block(toks, hi.pos);
        loop_pop();
        res({ eid: 0, k: K.forrange, name: name, lo: lo.node, hi: hi.node, body: body.node, line: ln, col: cl }, body.pos)
    } else {
        // C-style for
        // The init and step clauses are optional; only present clauses
        // update their local parser state.
        if (!is_punct(toks, p + 1, "(")) {
            return res(expect_err(toks, p + 1, "'(' or a loop variable after 'for'"), sync_stmt(toks, p + 1));
        };
        let pos = p + 2;  // skip 'for' '('
        let init: Node = { eid: 0, k: K.void, line: tline(toks, pos), col: tcol(toks, pos) };
        if (!is_punct(toks, pos, ";")) {
            let ir = parse_stmt(toks, pos, true);
            init = ir.node;
            if len(before_stmt) > 0 {
                before_stmt = [];
                init = { eid: 0, k: K.err, msg: "a for clause binds one name; destructure before the loop", line: tline(toks, pos), col: tcol(toks, pos) }
            }
            pos = ir.pos;
        };
        if (!is_punct(toks, pos, ";")) {
            return res(clause_err(toks, pos, init, "';'"), sync_stmt(toks, p + 1));
        };
        pos = pos + 1;  // ';'
        // No condition loops forever, as in C (a `return` leaves).
        let cond: Node = { eid: 0, k: K.bool, v: "true", line: tline(toks, pos), col: tcol(toks, pos) };
        if (!is_punct(toks, pos, ";")) {
            let cr = parse_expr(toks, pos);
            cond = cr.node;
            pos = cr.pos;
        };
        if (!is_punct(toks, pos, ";")) {
            return res(clause_err(toks, pos, cond, "';'"), sync_stmt(toks, p + 1));
        };
        pos = pos + 1;  // ';'
        let step: Node = { eid: 0, k: K.void, line: tline(toks, pos), col: tcol(toks, pos) };
        if (!is_punct(toks, pos, ")")) {
            let sr = parse_stmt(toks, pos, true);
            step = sr.node;
            pos = sr.pos;
        };
        if (!is_punct(toks, pos, ")")) {
            return res(clause_err(toks, pos, step, "')'"), sync_stmt(toks, p + 1));
        };
        pos = pos + 1;  // ')'
        loop_push("");
        let body = parse_block(toks, pos);
        loop_pop();
        res({ eid: 0, k: K.kw_for, init: init, cond: cond, step: step, body: body.node, line: ln, col: cl }, body.pos)
    }
};

// A for-header clause not followed by its separator: the clause's own
// error when it has one (that is the cause), else "expected SEP".
def clause_err(toks: [Tok], pos: long, clause: Node, sep: str) -> Node {
    if (clause.k == K.err) { clause }
    else {
        let e: Node = expect_err(toks, pos, sep);
        e
    }
};

// ── match ────────────────────────────────────────────────────────────────

def parse_match_try(toks: [Tok], p: long) -> Parsed {
    // `match` is a keyword only when an expression and `{` follow it.
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let nt = tt(toks, p + 1);
    let plain = { eid: 0, k: K.id, v: "match", line: ln, col: cl };
    if (nt == K.op || nt == K.eof) {
        res(plain, p + 1)
    } else if (nt == K.punct && !is_punct(toks, p + 1, "(") && !is_punct(toks, p + 1, "[") && !is_punct(toks, p + 1, "{")) {
        res(plain, p + 1)
    } else {
        let subj = parse_headed(toks, p + 1);
        if (is_punct(toks, subj.pos, "{")) {
            parse_match(toks, subj.node, subj.pos, ln, cl)
        } else {
            res(plain, p + 1)
        }
    }
};

// `match e { pattern if guard => value, ... }` is one test after another on a
// copy of e. types.y check_match_arms reads the tests back to say what no arm
// matches, and which arm never can.
def parse_match(toks: [Tok], subj: Node, bpos: long, ln: long, cl: long) -> Parsed {
    let tmp = "$m" + ln as str + "_" + cl as str;
    let tests: [Node] = [];
    let thens: [Node] = [];
    let fallback: Node = { eid: 0, k: K.matchend, e: node_id(tmp, ln, cl), line: ln, col: cl };
    let has_wild = false;
    let pos = bpos + 1;
    let go = true;
    while (go) {
        if (is_punct(toks, pos, "}")) {
            go = false;
        } else if (tt(toks, pos) == K.eof) {
            tests += { eid: 0, k: K.err, msg: "unclosed match (no '}' before end of input)", line: ln, col: cl };
            thens += block1({ eid: 0, k: K.void, line: ln, col: cl }, ln, cl);
            go = false;
        } else {
            let at = pos;
            let pr = parse_pattern(toks, pos, node_id(tmp, tline(toks, pos), tcol(toks, pos)), false);
            let asked: Node = { eid: 0, k: K.void, line: 0, col: 0 };
            pos = pr.pos;
            if is_kw(toks, pos, "if") {
                let guard = parse_guard(toks, pos + 1);
                pos = guard.pos;
                pr = guarded(pr, guard.node);
                asked = guard.node
            }
            let body: Node = { eid: 0, k: K.void, line: tline(toks, pos), col: tcol(toks, pos) };
            if (is_op(toks, pos, "=>")) {
                let br = parse_arm_body(toks, pos + 1);
                pos = br.pos;
                body = br.node;
            } else {
                body = { eid: 0, k: K.err, msg: "expected '=>' after a match pattern, got '" + tv(toks, pos) + "'", line: tline(toks, pos), col: tcol(toks, pos) };
                go = false;
            };
            // Do not call a name unused that only the guard reads.
            pr.binds = pr.binds.filter(b => b.k != K.decl || names_in(body, (b as Decl).name) || !names_in(asked, (b as Decl).name));
            if (has_wild) {
                fallback = { eid: 0, k: K.err, msg: "unreachable match arm after wildcard", line: tline(toks, at), col: tcol(toks, at) };
            } else if (pr.wild) {
                has_wild = true;
                fallback = pattern_body(pr, body, ln, cl);
            } else {
                tests += pr.test;
                thens += pattern_body(pr, body, ln, cl);
            };
            if (go) {
                if (is_punct(toks, pos, ",")) {
                    pos = pos + 1;
                } else if (is_punct(toks, pos, "}")) {
                } else {
                    tests += { eid: 0, k: K.err, msg: "expected ',' or '}' after a match arm, got '" + tv(toks, pos) + "'", line: tline(toks, pos), col: tcol(toks, pos) };
                    thens += block1({ eid: 0, k: K.void, line: ln, col: cl }, ln, cl);
                    go = false;
                };
            };
        };
    };
    let chain: Node = block1(fallback, ln, cl);
    let i = len(tests) - 1;
    while (i >= 0) {
        chain = { eid: 0, k: K.kw_if, cond: tests[i], then: thens[i], els: chain, has_else: true, line: ln, col: cl };
        i = i - 1;
    };
    let stmts: [Node] = [];
    stmts += { eid: 0, k: K.decl, kind: "let", name: tmp, typ: { k: K.tnone }, v: subj, line: ln, col: cl, nline: ln, ncol: cl };
    stmts += chain;
    let endp = pos;
    if (is_punct(toks, pos, "}")) { endp = pos + 1; };
    res({ eid: 0, k: K.block, stmts: stmts, line: ln, col: cl }, endp)
};

// The condition after a pattern. The `=>` that ends it belongs to the arm, so
// `ready =>` outside brackets is no arrow function here.
let guard_from = -1;
def parse_guard(toks: [Tok], p: long) -> Parsed {
    let outer = guard_from;
    guard_from = p;
    let r = parse_expr(toks, p);
    guard_from = outer;
    r
}
def ends_guard(toks: [Tok], p: long) -> bool { guard_from >= 0 && p >= guard_from && open_brackets(toks, guard_from, p) == 0 }
def open_brackets(toks: [Tok], from: long, to: long) -> long {
    let depth = 0;
    for i in from..to {
        if is_punct(toks, i, "(") || is_punct(toks, i, "[") || is_punct(toks, i, "{") { depth++ }
        else if is_punct(toks, i, ")") || is_punct(toks, i, "]") || is_punct(toks, i, "}") { depth-- }
    }
    depth
}

// The guard sees the pattern's names. The body binds them again.
def guarded(pr: PatRes, guard: Node) -> PatRes {
    let g = guard;
    let used = pr.binds.filter(b => b.k == K.decl && names_in(guard, (b as Decl).name));
    if len(used) > 0 { g = { eid: 0, k: K.block, stmts: used + guard, line: guard.line, col: guard.col } }
    { ...pr, test: pat_and(pr.test, g), wild: false }
}
def names_in(n: Node, name: str) -> bool {
    let found = false;
    node_schema.node_walk(n, c => { if c.k == K.id && (c as Leaf).v == name { found = true }; !found });
    found
}

// An arm is any expression; `{}` there is the empty block (void), not an
// empty record.
def parse_arm_body(toks: [Tok], p: long) -> Parsed {
    if (is_punct(toks, p, "{") && is_punct(toks, p + 1, "}")) {
        let none: [Node] = [];
        res({ eid: 0, k: K.block, stmts: none, line: tline(toks, p), col: tcol(toks, p) }, p + 2)
    } else {
        parse_expr(toks, p)
    }
};

def node_id(name: str, line: long, col: long) -> Node { { eid: 0, k: K.id, v: name, line, col } }
def let_node(name: str, v: Node, ln: long, cl: long) -> Decl {
    { eid: 0, k: K.decl, kind: "let", name: name, typ: { k: K.tnone }, v: v, line: ln, col: cl, nline: ln, ncol: cl }
};
def pattern_body(pr: PatRes, body: Node, line: long, col: long) -> Node { { eid: 0, k: K.block, stmts: pr.binds + body, line, col } }

// Both tests, the second only once the first holds. A void test always holds.
def pat_and(a: Node, b: Node) -> Node {
    if a.k == K.void { return b }
    if b.k == K.void { return a }
    { eid: 0, k: K.bin, op: "&&", l: a, r: b, line: a.line, col: a.col }
}
// `n`, which stands for what a pattern is tested against, at the token p.
def node_at(n: Node, toks: [Tok], p: long) -> Node {
    let line = tline(toks, p);
    let col = tcol(toks, p);
    if n.k == K.id { return { ...(n as Leaf), line, col } }
    if n.k == K.dot { return { ...(n as Dot), line, col } }
    { ...(n as Call), line, col }
}
def pat_call(fn: str, arg: Node) -> Node { mk_call(node_id(fn, arg.line, arg.col), [arg], arg.line, arg.col) }
def pat_equal(subj: Node, v: Node, pos: long) -> PatRes {
    { test: { eid: 0, k: K.bin, op: "==", l: subj, r: v, line: subj.line, col: subj.col }, binds: [], wild: false, pos }
}

// A pattern, tested against `subj`: a variable, or a part of one. It gives the
// test to make, the names it binds and whether it always matches.
//
//     A | B            either; both sides bind the same names
//     _  1  "x"  none  anything; a value
//     some(p)          an option's payload
//     T  T x  T { f }  a type, an enum case or a constant
//     { f: p, g }      a record with these fields
//     (p, q)           a tuple
//     (e)              what the expression e gives
//
// Inside another pattern a name alone is bound to what is there, unless it
// starts with a capital letter: that is a type, a case or a constant.
def parse_pattern(toks: [Tok], p: long, subj: Node, nested: bool) -> PatRes {
    nest++;
    if (nest > MAX_NEST) { too_deep("a pattern", tline(toks, p), tcol(toks, p)); };
    let first = parse_pattern_one(toks, p, subj, nested);
    let alts = [first];
    let pos = first.pos;
    while is_op(toks, pos, "|") {
        let next = parse_pattern_one(toks, pos + 1, node_at(subj, toks, pos + 1), nested);
        alts += next;
        pos = next.pos;
    }
    nest--;
    pattern_once(len(alts) == 1 ? first : pattern_either(alts, pos))
}

// A name binds one part of the value.
def pattern_once(pr: PatRes) -> PatRes {
    for i in 1..len(pr.binds) {
        let b = pr.binds[i];
        if b.k == K.err { return pr }
        for j in 0..i {
            if pr.binds[j].k != K.err && (pr.binds[j] as Decl).name == (b as Decl).name {
                let twice: Node = { eid: 0, k: K.err, msg: "'" + (b as Decl).name + "' is bound twice in this pattern", line: b.line, col: b.col };
                return { ...pr, binds: [twice] }
            }
        }
    }
    pr
}

// `A | B`: one test, and each name read from the side that matched.
def pattern_either(alts: [PatRes], pos: long) -> PatRes {
    let test = alts[0].test;
    let wild = alts[0].wild;
    for i in 1..len(alts) {
        test = { eid: 0, k: K.bin, op: "||", l: test, r: alts[i].test, line: test.line, col: test.col };
        if alts[i].wild { wild = true }
    }
    let binds: [Node] = [];
    for a in alts { for b in a.binds {
        if b.k == K.err { binds += b; continue }
        let name = (b as Decl).name;
        for other in alts {
            if other.binds.some(o => o.k == K.err || (o as Decl).name == name) { continue }
            return { test, binds: [{ eid: 0, k: K.err, msg: "each side of '|' must bind the same names: '" + name + "' is only on one", line: b.line, col: b.col }], wild, pos }
        }
    } }
    if len(binds) > 0 { return { test, binds, wild, pos } }
    for b in alts[0].binds {
        let name = (b as Decl).name;
        let i = len(alts) - 1;
        let value = pattern_value(alts[i], name);
        while i > 0 {
            i--;
            value = { eid: 0, k: K.kw_if, cond: alts[i].test, then: block1(pattern_value(alts[i], name), b.line, b.col), els: block1(value, b.line, b.col), has_else: true, line: b.line, col: b.col }
        }
        binds += let_node(name, value, b.line, b.col)
    }
    { test, binds, wild, pos }
}
def pattern_value(pr: PatRes, name: str) -> Node {
    for b in pr.binds { if (b as Decl).name == name { return (b as Decl).v } }
    { eid: 0, k: K.void, line: 0, col: 0 }
}

// A pattern that is a name alone, inside another one.
def pattern_name(toks: [Tok], p: long) -> bool {
    tt(toks, p) == K.id && tt(toks, p + 1) != K.id && !is_op(toks, p + 1, ".") && !is_punct(toks, p + 1, "{") && !is_punct(toks, p + 1, "(")
        && !(tv(toks, p) in ["_", "none"]) && !(tv(toks, p)[0] >= 'A' && tv(toks, p)[0] <= 'Z')
}

def parse_pattern_one(toks: [Tok], p: long, subj: Node, nested: bool) -> PatRes {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let t = tt(toks, p);
    let v = tv(toks, p);
    let always: Node = { eid: 0, k: K.void, line: ln, col: cl };
    if nested && pattern_name(toks, p) {
        let bound: Node = let_node(v, subj, ln, cl);
        { test: always, binds: [bound], wild: true, pos: p + 1 }
    } else if (t == K.id && v == "_") {
        { test: always, binds: [], wild: true, pos: p + 1 }
    } else if (t == K.id && v == "some" && is_punct(toks, p + 1, "(")) {
        parse_some_pattern(toks, p, subj)
    } else if (t == K.id && v == "none") {
        pat_equal(subj, node_id("none", ln, cl), p + 1)
    } else if (t == K.id) {
        parse_type_pattern(toks, p, subj)
    } else if (is_punct(toks, p, "{")) {
        parse_record_pattern(toks, p, subj)
    } else if (is_punct(toks, p, "(")) {
        if is_punct(toks, p + 1, "{") {
            let inner = parse_pattern_one(toks, p + 1, subj, true);
            if !is_punct(toks, inner.pos, ")") { return pattern_err(inner, toks, inner.pos, "')'") }
            return pattern_as(toks, inner.pos + 1, inner)
        }
        if pattern_tuple(toks, p) { return parse_tuple_pattern(toks, p, subj) }
        // read here: `(limit) =>` is not an arrow function
        let inner = parse_expr(toks, p + 1);
        let value = close_res(toks, inner.pos, ")", inner.node);
        let equal = pat_equal(subj, value.node, value.pos);
        if tt(toks, value.pos) == K.id {
            equal.binds += let_node(tv(toks, value.pos), subj, tline(toks, value.pos), tcol(toks, value.pos));
            equal.pos++;
        }
        equal
    } else {
        let value = parse_unary(toks, p);
        pat_equal(subj, value.node, value.pos)
    }
};

def pattern_err(pr: PatRes, toks: [Tok], pos: long, what: str) -> PatRes {
    { ...pr, binds: pr.binds + expect_err(toks, pos, what), pos }
}

// `(p, q)`: a comma outside inner brackets.
def pattern_tuple(toks: [Tok], p: long) -> bool {
    let depth = 0;
    let i = p;
    while tt(toks, i) != K.eof {
        if is_punct(toks, i, "(") || is_punct(toks, i, "[") || is_punct(toks, i, "{") { depth++ }
        else if is_punct(toks, i, ")") || is_punct(toks, i, "]") || is_punct(toks, i, "}") { depth-- }
        if depth == 0 { return false }
        if depth == 1 && is_punct(toks, i, ",") { return true }
        i++
    }
    false
}

// `subj` once it is known to hold a T.
def pattern_part(subj: Node, typ: Type, key: str, line: long, col: long) -> Node {
    { eid: 0, k: K.dot, obj: { eid: 0, k: K.narrow, e: subj, typ, line, col }, key, line, col, nline: line, ncol: col }
}

// Match what is at `part` too.
def pattern_with(pr: PatRes, inner: PatRes) -> PatRes {
    { test: pat_and(pr.test, inner.test), binds: pr.binds + inner.binds, wild: false, pos: inner.pos }
}

// A name after the pattern, bound to the whole value.
def pattern_as(toks: [Tok], pos: long, pr: PatRes) -> PatRes {
    if tt(toks, pos) != K.id { return { ...pr, pos } }
    let test = pr.test;
    while test.k == K.bin && (test as Bin).op == "&&" { test = (test as Bin).l }
    if test.k != K.rectest { return { ...pr, pos } }
    let of = test as Narrow;
    let line = tline(toks, pos);
    let col = tcol(toks, pos);
    { ...pr, binds: pr.binds + let_node(tv(toks, pos), { eid: 0, k: K.narrow, e: of.e, typ: of.typ, line, col }, line, col), pos: pos + 1 }
}

// `some(p)`: an option that holds a value, and what p says of it. `some()`
// matches any option that does.
def parse_some_pattern(toks: [Tok], p: long, subj: Node) -> PatRes {
    let there: PatRes = { test: pat_call("is_some", subj), binds: [], wild: false, pos: p + 2 };
    if !is_punct(toks, p + 2, ")") {
        there = pattern_with(there, parse_pattern(toks, p + 2, pat_call("unwrap", subj), true));
        if is_punct(toks, there.pos, ",") {
            there.binds += { eid: 0, k: K.err, msg: "'some' holds exactly one value", line: tline(toks, there.pos), col: tcol(toks, there.pos) };
            while (!is_punct(toks, there.pos, ")") && tt(toks, there.pos) != K.eof) { there.pos++ }
        }
    }
    if is_punct(toks, there.pos, ")") { there.pos++; return there }
    there.binds += { eid: 0, k: K.err, msg: "expected ')' to close 'some(', got '" + tv(toks, there.pos) + "'", line: tline(toks, there.pos), col: tcol(toks, there.pos) };
    there
};

// `f` or `f: p` for each field, with p at the `{`.
def parse_field_patterns(toks: [Tok], p: long, subj: Node, typ: Type, pr: PatRes) -> PatRes {
    let pos = p + 1;
    while !is_punct(toks, pos, "}") {
        let line = tline(toks, pos);
        let col = tcol(toks, pos);
        if is_op(toks, pos, "..") {
            let bad: Node = { eid: 0, k: K.err, msg: "'...' is not allowed in a match pattern", line, col };
            while !is_punct(toks, pos, "}") && tt(toks, pos) != K.eof { pos++ }
            return { ...pr, test: bad, pos: pos + 1 }
        }
        if !is_name_tok(toks, pos) { return pattern_err(pr, toks, pos, "a field name") }
        let name = tv(toks, pos);
        let part = pattern_part(subj, typ, name, line, col);
        if is_punct(toks, pos + 1, ":") {
            let inner = parse_pattern(toks, pos + 2, node_at(part, toks, pos + 2), true);
            pr = pattern_with(pr, inner);
            pos = inner.pos;
        } else {
            pr = { ...pr, binds: pr.binds + let_node(name, part, line, col) };
            pos++;
        }
        if !is_punct(toks, pos, ",") { break }
        pos++
    }
    if is_punct(toks, pos, "}") { return { ...pr, pos: pos + 1 } }
    { ...pr, binds: pr.binds + { eid: 0, k: K.err, msg: "expected '}' to close the field list, got '" + tv(toks, pos) + "'", line: tline(toks, pos), col: tcol(toks, pos) }, pos }
}

def parse_type_pattern(toks: [Tok], p: long, subj: Node) -> PatRes {
    let ln = tline(toks, p);
    let cl = tcol(toks, p);
    let atom = parse_type_name(toks, p, false);
    let bad = type_err(atom.node);
    let none: [Node] = [];
    if (bad.k == K.err) { return { test: bad, binds: none, wild: false, pos: atom.pos } };
    let pr: PatRes = { test: { eid: 0, k: K.rectest, e: subj, typ: atom.node, line: ln, col: cl }, binds: [], wild: false, pos: atom.pos };
    if is_punct(toks, pr.pos, "{") { pr = parse_field_patterns(toks, pr.pos, subj, atom.node, pr) }
    pattern_as(toks, pr.pos, pr)
};

// The fields named between the braces at p, for the test that they are there.
def pattern_keys(toks: [Tok], p: long) -> [str] {
    let keys: [str] = [];
    let depth = 0;
    let i = p;
    while tt(toks, i) != K.eof {
        if is_punct(toks, i, "(") || is_punct(toks, i, "[") || is_punct(toks, i, "{") { depth++ }
        else if is_punct(toks, i, ")") || is_punct(toks, i, "]") || is_punct(toks, i, "}") { depth-- }
        if depth == 0 { break }
        if depth == 1 && is_name_tok(toks, i) && (i == p + 1 || is_punct(toks, i - 1, ",")) { keys += tv(toks, i) }
        i++
    }
    keys
}

def parse_record_pattern(toks: [Tok], p: long, subj: Node) -> PatRes {
    let line = tline(toks, p);
    let col = tcol(toks, p);
    let typ: Type = { k: K.tpat, names: pattern_keys(toks, p) };
    let pr = parse_field_patterns(toks, p, subj, typ, { test: { eid: 0, k: K.rectest, e: subj, typ, line, col }, binds: [], wild: false, pos: p });
    pattern_as(toks, pr.pos, pr)
}

def parse_tuple_pattern(toks: [Tok], p: long, subj: Node) -> PatRes {
    let names: [str] = [];
    let line = tline(toks, p);
    let col = tcol(toks, p);
    // filled in as the parts are read
    let typ: Type = { k: K.tpat, names };
    let pr: PatRes = { test: { eid: 0, k: K.rectest, e: subj, typ, line, col }, binds: [], wild: false, pos: p };
    let pos = p + 1;
    while !is_punct(toks, pos, ")") {
        let part = pattern_part(subj, typ, tuple_key(len(names)), tline(toks, pos), tcol(toks, pos));
        names += tuple_key(len(names));
        let inner = parse_pattern(toks, pos, part, true);
        pr = pattern_with(pr, inner);
        pos = inner.pos;
        if !is_punct(toks, pos, ",") { break }
        pos++
    }
    if !is_punct(toks, pos, ")") { return pattern_err(pr, toks, pos, "',' or ')'") }
    pattern_as(toks, pos + 1, pr)
}

// ── top level: a program is a block of statements (no surrounding braces) ─

// Compiler role: tokens -> syntax tree.
//
// Implementation note: statements are parsed until eof, with `stmt_end` as the
// sync point that keeps a malformed statement from consuming the next one.
// Each case is a nominal record. Lower the enclosing type to the ordinary
// union representation so pattern checking and exhaustiveness stay shared.
def parse_enum(toks: [Tok], p: long, stmts: [Node]) -> long {
    let name = tv(toks, p + 1);
    let seen: [str] = [];
    let cases: [Type] = [];
    let shared: [Field] = [];
    let pos = p + 2;
    // `enum Node(line: long, col = 0) { ... }`: fields every case has
    if is_punct(toks, pos, "(") {
        let head = parse_type_record(toks, pos, ")");
        let err = type_err(head.node);
        if err.k == K.err { stmts += err; return sync_stmt(toks, head.pos) }
        shared = (head.node as TRec).fields;
        pos = head.pos;
        if !is_punct(toks, pos, "{") {
            stmts += expect_err(toks, pos, "'{' and the cases of the enum");
            return sync_stmt(toks, pos)
        }
    }
    pos++;
    while true {
        let line = tline(toks, pos);
        let col = tcol(toks, pos);
        if tt(toks, pos) != K.id {
            stmts += expect_err(toks, pos, "an enum case");
            return sync_stmt(toks, pos)
        }
        let member = name + "." + tv(toks, pos);
        let fields = shared[:];
        let next = pos + 1;
        if is_punct(toks, next, "{") {
            let payload = parse_type_record(toks, next, "}");
            let err = type_err(payload.node);
            if err.k == K.err { stmts += err; return sync_stmt(toks, payload.pos) }
            if payload.node.k != K.trec { stmts += expect_err(toks, pos, "a record payload") }
            else {
                for f in (payload.node as TRec).fields {
                    if shared.some(e => e.name == f.name) {
                        stmts += json_err("'" + f.name + "' is already a field of every case of " + name, line, col)
                    } else { fields += f }
                }
            }
            next = payload.pos;
        }
        if member in seen { stmts += json_err("duplicate enum case " + member, line, col) }
        else {
            seen += member;
            cases += { k: K.tname, name: member };
            stmts += { eid: 0, k: K.typedef, name: member, typ: { k: K.tdistinct, of: { k: K.trec, fields } }, line, col };
        }
        pos = next;
        if is_punct(toks, pos, ",") { pos++ }
        else if !is_punct(toks, pos, "}") {
            stmts += expect_err(toks, pos, "',' or '}'");
            return sync_stmt(toks, pos)
        }
        if is_punct(toks, pos, "}") { break }
    }
    stmts += { eid: 0, k: K.typedef, name: name, typ: { k: K.tunion, ts: cases }, line: tline(toks, p), col: tcol(toks, p) };
    pos++;
    if (is_punct(toks, pos, ";")) { pos++; };
    pos
};

// Separate executable file setup from module declarations. Inline tests
// are clients of the module, never a second way to run its entry script.
def worker_program(nodes: [Node]) -> [Node] {
    let globals: [Node] = [];
    let body: Block = { eid: 0, k: K.block, stmts: [], line: 1, col: 1 };
    let line = 1;
    for n in nodes {
        if import_file(n.line) != 0 || n.k == K.typedef || n.k == K.err {
            globals += n;
            continue
        }
        line = n.line;
        if tests.worker_implicit {
            // Generic expansion inserts receiver definitions at the call
            // site (including std.test mocks). They require module scope,
            // unlike ordinary helpers that can close over file setup.
            if n.k == K.decl {
                let d = n as Decl;
                if d.kind == "native" || method_key(d.name) != "" || ctor_key(d.name) != "" {
                    globals += n;
                    continue
                }
            }
            body.stmts += n
        } else if n.k == K.decl {
            let d = n as Decl;
            // A dynamic initializer might invoke main. Don't guess: dependent
            // tests must move it into explicit setup or a factory.
            if d.kind == "def" || d.kind == "native" || !dynamic_init(d.v) { globals += n }
        } else if n.k == K.call {
            let callee = (n as Call).callee;
            if callee.k == K.dot && (callee as Dot).key == "worker_scope" && is_id_named((callee as Dot).obj, "YTestRuntime") {
                body.stmts += n
            }
        }
    }
    let path: Node = { eid: 0, k: K.str, v: tests.worker_events, line, col: 1 };
    globals += worker_call("worker_init", [path], line, 1);
    globals += scope_call(tests.worker_file, body, line, 1);
    globals += worker_call("worker_done", [], line, 1);
    globals
}

def dynamic_init(n: Node) -> bool {
    let dynamic = false;
    node_walk(n, e => {
        if e.k == K.call || e.k == K.assign || e.k == K.incdec { dynamic = true };
        !dynamic && e.k != K.func
    });
    dynamic
}

def parse_program(toks: [Tok], context?: GenericEnv, source: str = "", plan?: BodyPlan) -> Block {
    let previous_source = parse_source;
    parse_source = source;
    let env: GenericEnv = { files: [], mods: [], flat: [], libs: [] };
    if (context != none) { env = context!; };
    let expanded = generics.specialize(toks, env);
    if parsing_tests || checking_tests { plan = none }
    if let some(p) = plan {
        p.program = expanded; p.source = source; p.spans = [];
        p.first_method = method_seq; p.retry = false
    }
    let result = parse_expanded(expanded, plan);
    parse_source = previous_source;
    result
}

def replay_program(plan: BodyPlan) -> Block {
    let previous = parse_source;
    parse_source = plan.source;
    method_seq = plan.first_method;
    let result = parse_expanded(plan.program, none);
    parse_source = previous;
    result
}

def parse_expanded(expanded: GenProgram, plan: BodyPlan?) -> Block {
    let toks = expanded.toks;
    let stmts: [Node] = [];
    let pos = 0;
    let gi = 0;
    while (true) {
        while (gi < len(expanded.inserts) && expanded.inserts[gi].at <= pos) {
            stmts += expanded.inserts[gi].nodes;
            if (expanded.inserts[gi].at == pos) { pos++; };  // declaration keyword
            gi++;
        };
        if (tt(toks, pos) == K.eof) { break; };
        if (tv(toks, pos) == "enum" && tt(toks, pos + 1) == K.id && (is_punct(toks, pos + 2, "{") || is_punct(toks, pos + 2, "("))) {
            pos = parse_enum(toks, pos, stmts);
            continue;
        };
        let before = pos;
        let s = if tt(toks, pos) == K.id && tv(toks, pos) == "cabi" && tt(toks, pos + 1) == K.str {
            parse_cabi(toks, pos)
        } else if let some(b) = plan { parse_stmt(toks, pos, false, b) }
        else { parse_stmt(toks, pos) };
        take_before(stmts);
        if let some(p) = plan {
            if len(p.spans) && p.spans[len(p.spans) - 1].index < 0 {
                p.spans[len(p.spans) - 1].index = len(stmts)
            }
        }
        stmts += s.node;
        pos = stmt_end(toks, before, s.pos, s.node, stmts);
        // safety: if a statement made no progress, bail to avoid infinite loop
        // NOTE: `0;` tail — the while body must be void-typed (see the
        // parse_block note).
        if (pos == before) {
            pos++;
        };
    };
    // A ndef owns an assembly label, so it cannot share its name with
    // another top-level declaration of the same unit. This is the only place
    // that can see it: renaming makes every name unique, so by the time the
    // checker runs the two would look like different names.
    let clash: [Node] = [];
    stmts.foreach((el, ci) => {
        let cs: Node = el;
        if (cs.k == K.decl) {
            let cdec = cs as Decl;
            if (cdec.kind == "native") {
                stmts.foreach((e, co) => {
                    let os: Node = e;
                    if (os.k == K.decl) {
                        let odec = os as Decl;
                        if (co != ci && odec.name == cdec.name) {
                            clash += { eid: 0, k: K.err, msg: "'" + cdec.name + "' is a ndef and is declared again at the top level (a ndef cannot share a name)", line: cdec.line, col: cdec.col };
                        };
                    };
                });
            };
        };
    });
    let all: [Node] = [];
    all += clash;
    if plan != none && len(clash) { for span in plan!.spans { span.index += len(clash) } }
    if parsing_tests { all += worker_program(cov.instrument_ast(stmts)) }
    else { all += stmts }
    { eid: 0, k: K.block, stmts: all, line: 1, col: 1 }
};



// ── a name index (types.y lookup, lint.y) ─────────────────────────────────
// str -> long, the last put of a name wins: open addressing over a power
// of two, doubled at half full. `hs` holds each slot's hash (-1 is a free
// slot), so a probe compares one word and only then the names: an empty
// slot and a different hash never reach the string compare, which is what
// most of a lookup's cost used to be (a self-compile spent 6.7% of its
// instructions probing and 1% in y_str_eq on free slots).
type NameIx = { keys: [str], vals: [long], hs: [long], n: long };

// A name's hash: its length and six bytes spread over it. A hash collision
// only costs one more probe -- equality is still y_str_eq -- while hashing
// every byte cost ~10 instructions each (an indexed load with its bounds
// check) and lookups are the checker's largest single table cost. The
// generated names this compiler sees are long (`yfn_1653_normnode$1652`),
// and they differ at the end, so the tail bytes are part of the sample.
def name_hash(k: str) -> long {
    let n = len(k);
    let h = (n + 1) * 2654435761;
    if (n > 0) {
        h = (h * 16777619 + k[0]) & 1073741823;
        h = (h * 16777619 + k[n - 1]) & 1073741823;
        h = (h * 16777619 + k[n >> 1]) & 1073741823;
    };
    if (n > 3) {
        h = (h * 16777619 + k[1]) & 1073741823;
        h = (h * 16777619 + k[n - 2]) & 1073741823;
    };
    if (n > 8) {
        h = (h * 16777619 + k[n >> 2]) & 1073741823;
        h = (h * 16777619 + k[(n >> 2) * 3]) & 1073741823;
    };
    h & 1073741823
};

def nameix_new(cap: long) -> NameIx {
    let keys: [str] = [];
    let vals: [long] = [];
    let hs: [long] = [];
    for i in 0..cap {
        keys += "";
        vals += 0;
        hs += -1;
    };
    { keys: keys, vals: vals, hs: hs, n: 0 }
};

// The slot of k in keys: where it is, or the free one it would take.
def nameix_slot(hs: [long], keys: [str], k: str, h: long) -> long {
    let mask = len(keys) - 1;
    let s = (h ^ (h >> 15)) & mask;
    while (true) {
        let hv = hs[s];
        if (hv < 0) { break; };
        if (hv == h && keys[s] == k) { break; };
        s = (s + 1) & mask;
    };
    s
};

def nameix_put(m: NameIx, k: str, v: long) -> void {
    if ((m.n + 1) * 2 > len(m.keys)) {
        let ok = m.keys;
        let ov = m.vals;
        let oh = m.hs;
        let big = nameix_new(len(ok) * 2);
        let bk = big.keys;
        let bv = big.vals;
        let bh = big.hs;
        ok.foreach((el, i) => {
            let e: str = el;
            let hv = oh[i];
            if (hv >= 0) {
                let s = nameix_slot(bh, bk, e, hv);
                bk[s] = e;
                bv[s] = ov[i];
                bh[s] = hv;
            };
        });
        m.keys = bk;
        m.vals = bv;
        m.hs = bh;
    };
    let keys = m.keys;
    let vals = m.vals;
    let hs = m.hs;
    let h = name_hash(k);
    let s = nameix_slot(hs, keys, k, h);
    if (hs[s] < 0) { m.n = m.n + 1; hs[s] = h; };
    keys[s] = k;
    vals[s] = v;
};

// The value put last for k, or -1.
def nameix_get(m: NameIx, k: str) -> long {
    let keys = m.keys;
    let hs = m.hs;
    let h = name_hash(k);
    let s = nameix_slot(hs, keys, k, h);
    if (hs[s] < 0) { -1 } else { let vals = m.vals; vals[s] }
};

export { ASSERT_SOURCE_COL, test_mode, test_check_mode, output_name, another_parent, PType, ParsedArgs, parse_args, stmt_diverges, parse_program, parse_expr, parse_type_full, type_word_names, result_type_names, max_view_rank, nameix_new, nameix_put, nameix_get,
    method_key, accessor_kind, ctor_key, operator_word, Field, NameIx, RetNote, is_op, is_punct, parse_stmt, tclamp, type_err,
    BodyPlan, BodySpan, body_plan, parse_body, replay_program,
    P_NOALLOC, P_DETERMINISTIC, P_PURE, P_COMPUTE, P_TOTAL, promise_bit, promise_expand, promise_badges, promise_words, promise_desc };
