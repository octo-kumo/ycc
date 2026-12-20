// Monomorphization. Collect declarations before visiting uses (including
// forward references), then parse one ordinary declaration per specialization.
// The instance queue is also the recursion guard: a recursive edge sees the
// name that was assigned before its body was parsed.
import types from "./types.y";
import tags from "./tags.y";
import lexer from "./lexer.y";
import decl_scan from "./decl_scan.y";
import imscope from "./import_scope.y";

type GenLibrary = { name: str, tokens: [Tok] };
type GenericEnv = { files: [long], mods: [str], flat: [str], libs: [GenLibrary] };
// A source declaration leaves its keyword at `at` until statement parsing.
// Synthetic aliases and library instances precede all tokens (at = -1).
type GenInsert = { at: long, nodes: [Node] };
type GenProgram = { toks: [Tok], inserts: [GenInsert] };
type GenTemplate = { name: str, scope: str, library: bool, start: long, end: long,
    params: [str], head: Tok, id: Tok, body: [Tok], nodes: [Node] };
type GenBinding = { param: str, arg: str };
type GenJob = { decl: GenTemplate, name: str, args: [GenBinding], at: Tok, depth: long };
type GenState = { env: GenericEnv, decls: [GenTemplate], jobs: [GenJob], aliases: [Node],
    instances: NameIx, arguments: NameIx, errors: [Node], budget: long };
type GenArgs = { args: [[Tok]], pos: long, tail: str };

// Only the parser's type-name positions consult this frame. In particular
// neither a field called T nor a value binding named T is substituted.
let gen_bindings: [GenBinding] = [];

def gen_named_type(name: str) -> Type {
    foreach (b in gen_bindings) {
        if (b.param == name) { return { k: K.tname, name: b.arg }; };
    };
    { k: K.tname, name: name }
};

def gen_scope(env: GenericEnv, t: Tok) -> str {
    if (t.line > 0 && t.line <= len(env.files)) {
        let i = env.files[t.line - 1];
        if (i < len(env.mods)) { return env.mods[i]; };
    };
    ""
};

def gen_error(st: GenState, t: Tok, msg: str) -> void {
    if (len(st.errors) == 0) { st.errors += { k: K.err, msg: msg, line: t.line, col: t.col }; };
};

// Split a list only at its own commas. In this context >> and >>> close
// nested types; keep any suffix (including = in Box<T>=...) for the caller.
def gen_args(st: GenState, ts: [Tok], open: long, end: long) -> GenArgs {
    let args: [[Tok]] = [];
    let arg: [Tok] = [];
    let depth = 0;
    let brackets = 0;
    for i in open + 1..end {
        let t = ts[i];
        if (t.t == K.punct) {
            if (t.v == "(" || t.v == "[" || t.v == "{") { brackets++; }
            else if (t.v == ")" || t.v == "]" || t.v == "}") { brackets--; };
            if (brackets < 0 || (brackets == 0 && t.v == ";")) { break; };
            if (t.v == "," && depth == 0 && brackets == 0) {
                args += arg;
                let fresh: [Tok] = [];
                arg = fresh;
                continue;
            };
        } else if (t.t == K.op && t.v == "<") {
            depth++;
            if (depth > 64) { gen_error(st, t, "generic arguments nest too deeply"); break; };
        }
        else if (t.t == K.op && t.v.starts_with(">")) {
            let n = 0;
            while (n < len(t.v) && t.v[n] == '>') {
                if (depth == 0) {
                    if (len(arg) > 0 || len(args) > 0) { args += arg; };
                    return { args: args, pos: i + 1, tail: t.v[n + 1:] };
                };
                depth--;
                arg += {...t, v: ">", col: t.col + n};
                n++;
            };
            if (n < len(t.v)) { arg += {...t, v: t.v[n:], col: t.col + n}; };
            continue;
        };
        arg += t;
    };
    gen_error(st, ts[open], "expected '>' to close generic arguments");
    { args: args, pos: end, tail: "" }
};

def gen_collect(st: GenState, ts: [Tok], lib: str) -> void {
    let p = 0;
    let braces = 0;
    while (p + 2 < len(ts) && len(st.errors) == 0) {
        let h = ts[p];
        if (h.t == K.punct) {
            if (h.v == "{") { braces++; } else if (h.v == "}") { braces--; };
        };
        let fn = h.t == K.kw && h.v == "def";
        if (!(fn || (h.t == K.id && h.v == "type")) || ts[p + 1].t != K.id || !is_op(ts, p + 2, "<")) {
            p++;
            continue;
        };
        let id = ts[p + 1];
        if (braces != 0) { gen_error(st, id, "generic declarations must be at the top level"); return; };
        let scope = lib == "" ? gen_scope(st.env, h) : lib;
        foreach (d in st.decls) {
            if (d.scope == scope && d.name == id.v) {
                gen_error(st, id, "duplicate generic declaration '" + id.v + "'");
                return;
            };
        };
        let a = gen_args(st, ts, p + 2, len(ts) - 1);
        let params: [str] = [];
        foreach (arg in a.args) {
            if (len(arg) != 1 || arg[0].t != K.id || arg[0].v in type_word_names()) {
                gen_error(st, id, "expected a type parameter name in '" + id.v + "'");
                return;
            };
            let name = arg[0].v;
            if (name in params) { gen_error(st, arg[0], "duplicate type parameter '" + name + "'"); return; };
            params += name;
        };
        if (len(params) == 0) { gen_error(st, id, "expected a type parameter in '" + id.v + "'"); return; };
        let start = a.pos;
        if (fn && (a.tail != "" || !is_punct(ts, start, "("))) {
            gen_error(st, id, "expected '(' after generic function parameters"); return;
        };
        let body: [Tok] = [];
        if (a.tail != "") { body += {...ts[start - 1], v: a.tail}; };
        if (!fn && !(a.tail == "=" || (a.tail == "" && is_op(ts, start, "=")))) {
            gen_error(st, id, "expected '=' after generic type parameters"); return;
        };
        let end = decl_scan.scan_decl_end(ts, start, h.v);
        if (end < 0) { gen_error(st, ts[start], "unterminated generic declaration"); return; };
        if (fn && !is_punct(ts, end - 1, "}")) { gen_error(st, ts[end], "expected a generic function body"); return; };
        for i in start..end { body += ts[i]; };
        if (is_punct(ts, end, ";")) { end++; };
        if (import_advanced) { import_info.templates += import_qualified(scope, id.v); };
        st.decls += { name: id.v, scope: scope, library: lib != "", start: p, end: end,
            params: params, head: h, id: id, body: body, nodes: [] };
        p = end;
    };
};

// Intern each argument as an ordinary type alias. This lets the parser and
// renamer handle precedence, recursive types and validation even when the
// parameter is unused. Passing T on to another template reuses its alias.
def gen_argument(st: GenState, ts: [Tok], at: Tok) -> str {
    if (len(ts) == 0) { gen_error(st, at, "expected a generic type argument"); return ""; };
    if (len(ts) == 1 && ts[0].t == K.id) {
        foreach (b in gen_bindings) { if (b.param == ts[0].v) { return b.arg; }; };
    };
    let scope = gen_scope(st.env, at);
    let key = scope;
    for i in 0..len(ts) {
        let t = ts[i];
        // Include only parameters actually mentioned by this argument.
        // F<long> inside F<T> must reuse the outer F<long> instance.
        if (t.t == K.id) {
            foreach (b in gen_bindings) { if (b.param == t.v) { key += ":" + b.arg; }; };
        };
        key += " " + t.t as str + ":" + len(t.v) as str + ":" + t.v;
    };
    let ix = nameix_get(st.arguments, key);
    if (ix < 0) {
        ix = st.arguments.n;
        nameix_put(st.arguments, key, ix);
        ts += {...at, t: K.eof, v: ""};
        let r = parse_type_full(ts, 0);
        let bad = type_err(r.node);
        if (bad.k == K.err) { st.errors += bad; return ""; };
        if (r.pos != len(ts) - 1) { gen_error(st, ts[tclamp(ts, r.pos)], "expected a generic type argument"); return ""; };
        st.aliases += { k: K.typedef, name: "$arg" + ix as str, typ: r.node, line: at.line, col: at.col };
    };
    (scope == "" ? "" : scope + ".") + "$arg" + ix as str
};

def gen_instance(st: GenState, d: GenTemplate, args: [[Tok]], at: Tok, depth: long) -> str {
    if (len(args) != len(d.params)) {
        let noun = len(d.params) == 1 ? " type argument" : " type arguments";
        gen_error(st, at, "generic '" + d.name + "' expects " + len(d.params) as str + noun + ", got " + len(args) as str);
        return "";
    };
    let key = d.scope + "." + d.name;
    if (d.library) { key += ":" + gen_scope(st.env, at); };
    let bindings: [GenBinding] = [];
    for i in 0..len(args) {
        let arg = gen_argument(st, args[i], at);
        bindings += { param: d.params[i], arg: arg };
        key += ":" + arg;
    };
    let ix = nameix_get(st.instances, key);
    if (ix < 0) {
        ix = len(st.jobs);
        nameix_put(st.instances, key, ix);
        st.budget -= len(d.body);
        if (depth > 64 || st.budget < 0) {
            gen_error(st, at, "generic specialization limit exceeded for '" + d.name + "'");
            return "";
        };
        st.jobs += { decl: d, name: d.name + "$g" + ix as str, args: bindings, at: at, depth: depth };
    };
    d.name + "$g" + ix as str
};

def gen_lookup(st: GenState, scope: str, name: str) -> long {
    for i in 0..len(st.decls) {
        let d = st.decls[i];
        if (d.name == name && d.scope == scope) { return i; };
    };
    -1
};

// Infer at the same point as explicit specialization. A missing argument
// stays unknown until all parameters have contributed their constraints.
def gen_actual(ts: [Tok], before: long, arg: Node, depth: long) -> Type {
    if (depth > 32) { return { k: K.tnone }; };
    if (arg.k == K.cast) { return (arg as Narrow).typ; };
    if (arg.k == K.bin) {
        let bin = arg as Bin;
        let l = self(ts, before, bin.l, depth + 1);
        let r = self(ts, before, bin.r, depth + 1);
        if (l.k != K.tnone && r.k != K.tnone) { return types.binary_result(bin.op, l, r); };
    } else if (arg.k == K.rec) {
        let rec = arg as RecLit;
        let fields: [Field] = [];
        for i in 0..len(rec.keys) {
            let ft = self(ts, before, rec.vals[i], depth + 1);
            if (rec.keys[i] == "..." || ft.k == K.tnone) { return { k: K.tnone }; };
            fields += { name: rec.keys[i], opt: false, typ: ft };
        };
        return { k: K.trec, fields: fields };
    } else if (arg.k == K.index) {
        let base = self(ts, before, (arg as Index).arr, depth + 1);
        if (base.k == K.tarr || base.k == K.tarrfix) { return types.arr_elem_of(base); };
        if (base.k == K.tstr) { return { k: K.tbyte }; };
    } else if (arg.k == K.dot) {
        let dot = arg as Dot;
        let base = self(ts, before, dot.obj, depth + 1);
        if (base.k == K.trec) { return types.member_field_type(base, dot.key); };
    } else if (arg.k == K.array) {
        let xs = (arg as ArrLit).elems;
        if (len(xs) > 0) {
            let elem = self(ts, before, xs[0], depth + 1);
            if (elem.k != K.tnone) { return { k: K.tarr, of: elem }; };
        };
    } else if (arg.k == K.call) {
        let c = arg as Call;
        if (c.callee.k == K.id && (c.callee as Leaf).v == "some" && len(c.args) == 1) {
            return { k: K.topt, of: self(ts, before, c.args[0], depth + 1) };
        };
        if (c.callee.k == K.id) {
            let name = (c.callee as Leaf).v;
            for i in 1..len(ts) - 1 {
                if (ts[i].v != name || ts[i - 1].v != "def" || !is_punct(ts, i + 1, "(")) { continue; };
                let nesting = 1;
                let j = i + 2;
                while (j < len(ts) && nesting > 0) {
                    if (is_punct(ts, j, "(")) { nesting++; };
                    if (is_punct(ts, j, ")")) { nesting--; };
                    j++;
                };
                if (j + 1 < len(ts) && is_op(ts, j, "->")) { return parse_type_full(ts, j + 1).node; };
            };
        };
    } else if (arg.k == K.id) {
        let name = (arg as Leaf).v;
        let braces = 0;
        let i = before - 1;
        while (i > 0) {
            if (is_punct(ts, i, "}")) { braces++; }
            else if (is_punct(ts, i, "{") && braces > 0) { braces--; }
            else if (braces == 0 && ts[i].t == K.id && ts[i].v == name && import_file(ts[i].line) == import_file(arg.line)) {
                let decl = ts[i - 1].v == "let" || ts[i - 1].v == "const";
                if (is_punct(ts, i + 1, ":") && (decl || ts[i - 1].v == "(" || ts[i - 1].v == ",")) {
                    return parse_type_full(ts, i + 2).node;
                };
                if (decl && is_op(ts, i + 1, "=")) {
                    return self(ts, i - 1, parse_expr(ts, i + 2).node, depth + 1);
                };
            };
            i--;
        };
    };
    litt.lit_type(arg)
};

def gen_constrain(st: GenState, d: GenTemplate, got: Type, want: Type, found: [str], at: Tok) -> void {
    if (got.k == K.tnone) { return; };
    if (want.k == K.tname) {
        let nm = (want as TName).name;
        for i in 0..len(d.params) {
            if (nm != d.params[i]) { continue; };
            let spelling = types.tstr(got);
            if (found[i] != "" && found[i] != spelling) {
                gen_error(st, at, "ambiguous type argument '" + nm + "' for '" + d.name + "': " + found[i] + " and " + spelling);
            };
            found[i] = spelling;
        };
    } else if (got.k == want.k && (got.k == K.tarr || got.k == K.topt)) {
        self(st, d, (got as TOf).of, (want as TOf).of, found, at);
    } else if (got.k == K.tmap && want.k == K.tmap) {
        self(st, d, (got as TMap).key, (want as TMap).key, found, at);
        self(st, d, (got as TMap).of, (want as TMap).of, found, at);
    };
};

def gen_inferred(st: GenState, d: GenTemplate, ts: [Tok], start: long, open: long) -> GenArgs {
    let found: [str] = [];
    for i in 0..len(d.params) { found += ""; };
    let actual = parse_args(ts, open + 1);
    let pos = 1;
    for i in 0..len(actual.args) {
        if (i < len(actual.names) && actual.names[i] != "") {
            pos = 1;
            while (pos + 2 < len(d.body) && is_punct(d.body, pos + 1, ":") && d.body[pos].v != actual.names[i]) {
                pos = parse_type_full(d.body, pos + 2).pos + 1;
            };
            if (pos + 2 >= len(d.body) || !is_punct(d.body, pos + 1, ":")) { break; };
        };
        if (pos + 2 >= len(d.body) || !is_punct(d.body, pos + 1, ":")) { break; };
        let formal = parse_type_full(d.body, pos + 2);
        let arg = actual.args[i];
        gen_constrain(st, d, gen_actual(ts, start, arg, 0), formal.node, found, {...ts[start], line: arg.line, col: arg.col});
        pos = formal.pos + 1;
    };
    let args: [[Tok]] = [];
    for i in 0..len(found) {
        if (found[i] == "") {
            gen_error(st, ts[start], "missing type argument '" + d.params[i] + "' for '" + d.name + "' (cannot infer from arguments)");
            break;
        };
        let tokens = lexer.tokenize(found[i]);
        args += [tokens[:len(tokens) - 1]];
    };
    { args: args, pos: open, tail: "" }
};

// Only declared templates consume angle brackets. A comparison, shift,
// literal, or another parser form (e.g. json.decode<T>) keeps its tokens.
def gen_expand(st: GenState, ts: [Tok], lo: long, hi: long, scope: str, depth: long, check_only: bool, out: [Tok]) -> void {
    let p = lo;
    while (p < hi && len(st.errors) == 0) {
        let t = ts[p];
        let q = p;
        if (t.t == K.id && p + 3 < hi && is_op(ts, p + 1, ".") && ts[p + 2].t == K.id) { q += 2; };
        let implicit = q + 1 < hi && is_punct(ts, q + 1, "(");
        if (t.t != K.id || q + 1 >= hi || (!implicit && !is_op(ts, q + 1, "<")) || (p > lo && is_op(ts, p - 1, "."))) {
            out += t; p++; continue;
        };
        let nm = ts[q].v;
        let ns = scope == "" ? gen_scope(st.env, t) : scope;
        if (p != q) { ns = t.v in st.env.flat ? "" : t.v; };
        let mapped = if (import_advanced) { import_binding(t.line, if (p == q) { nm } else { t.v + "." + nm }) } else { "" };
        if (mapped != "") {
            let cut = index_of(mapped, ".");
            ns = if (cut < 0) { "" } else { mapped[:cut] };
            nm = mapped[cut + 1:];
        } else if (p != q && import_hidden(t.line, t.v)) {
            out += t; p++; continue;
        };
        let ix = gen_lookup(st, ns, nm);
        if (ix < 0 && p == q && ns != "") { ix = gen_lookup(st, "", nm); };
        if (ix < 0) { out += t; p++; continue; };
        let d = st.decls[ix];
        if (implicit && (d.head.v != "def" || check_only)) { out += t; p++; continue; };
        if (!d.library) {
            let problem = private_member(import_file(d.id.line), d.name, t.line);
            if (problem != "") { gen_error(st, t, problem); return; };
        };
        let r = if (implicit) { gen_inferred(st, d, ts, p, q + 1) } else { gen_args(st, ts, q + 1, hi) };
        let args: [[Tok]] = [];
        foreach (arg in r.args) {
            let inner: [Tok] = [];
            self(st, arg, 0, len(arg), scope, depth, check_only, inner);
            if (check_only) {
                inner += {...t, t: K.eof, v: ""};
                let parsed = parse_type_full(inner, 0);
                if (parsed.pos != len(inner) - 1 || type_err(parsed.node).k == K.err) {
                    gen_error(st, t, "expected a generic type argument");
                };
            };
            args += inner;
        };
        if (!d.library && p != q && ns != "") { out += t; out += ts[p + 1]; };
        let name = nm;
        if (!check_only || len(args) != len(d.params)) { name = gen_instance(st, d, args, t, depth); };
        if (!d.library && p == q && mapped != "" && ns != "") { name = ns + "." + name; };
        out += {...ts[q], v: name};
        if (r.tail != "") { out += {...ts[r.pos - 1], v: r.tail}; };
        p = r.pos;
    };
};

def gen_parse_decl(st: GenState, d: GenTemplate, name: str, at: Tok, depth: long, check_only: bool) -> Node {
    let ts: [Tok] = [d.head, {...d.id, v: name}];
    let body = d.body;
    if (d.library) {
        // Pack templates have no source file in this unit. Their nested uses
        // and their declarations must belong to the same consuming module.
        for i in 0..len(ts) { ts[i] = {...ts[i], line: at.line, col: at.col}; };
        let local: [Tok] = [];
        foreach (t in body) { local += {...t, line: at.line, col: at.col}; };
        body = local;
    };
    gen_expand(st, body, 0, len(body), d.scope, depth, check_only, ts);
    ts += {...at, t: K.eof, v: ""};
    let r = parse_stmt(ts, 0);
    if (r.pos != len(ts) - 1) { gen_error(st, ts[tclamp(ts, r.pos)], "unexpected token in generic declaration '" + d.name + "'"); };
    r.node
};

def gen_syntax(st: GenState, node: Node) -> void {
    if (node.k == K.err) { st.errors += node; }
    else { node_each_child(node, (child: Node) => gen_syntax(st, child)); };
};

def specialize(ts: [Tok], env: GenericEnv) -> GenProgram {
    // The ordinary path scans once, with no copy of the token stream.
    let user = false;
    let result = false;
    for i in 1..len(ts) {
        if (ts[i].t != K.op || ts[i].v != "<" || ts[i - 1].t != K.id) { continue; };
        let nm = ts[i - 1].v;
        if (i >= 2 && (ts[i - 2].v == "type" || ts[i - 2].v == "def")) { user = true; };
        if (nm == "Result" || nm == "Ok" || nm == "Err") { result = true; };
    };
    if (!user && !result && len(env.libs) == 0) { return { toks: ts, inserts: [] }; };
    let st: GenState = { env: env, decls: [], jobs: [], aliases: [], instances: nameix_new(16), arguments: nameix_new(16), errors: [], budget: 1000000 };
    if (user) { gen_collect(st, ts, ""); };
    let nuser = len(st.decls);
    if (result) {
        gen_collect(st, lexer.tokenize("type Ok<T> = { value: T }; type Err<E> = { error: E }; type Result<T,E> = { value: T } | { error: E };"), "$result");
        for i in nuser..len(st.decls) { st.decls[i].scope = ""; };
    };
    foreach (lib in env.libs) { gen_collect(st, lib.tokens, lib.name); };
    let out: [Tok] = [];
    let inserts: [GenInsert] = [{ at: -1, nodes: st.aliases }];
    for i in nuser..len(st.decls) { inserts += { at: -1, nodes: st.decls[i].nodes }; };
    let start = 0;
    for i in 0..nuser {
        let d = st.decls[i];
        gen_expand(st, ts, start, d.start, "", 0, false, out);
        inserts += { at: len(out), nodes: d.nodes };
        // Removing the whole declaration could join expressions on either
        // side, e.g. turn a following array literal into an index.
        out += d.head;
        start = d.end;
    };
    gen_expand(st, ts, start, len(ts) - 1, "", 0, false, out);
    let j = 0;
    while (j < len(st.jobs) && len(st.errors) == 0) {
        let job = st.jobs[j];
        gen_bindings = job.args;
        let d = job.decl;
        d.nodes += gen_parse_decl(st, d, job.name, job.at, job.depth + 1, false);
        gen_bindings = [];
        j++;
    };
    // Reject syntax errors in uninstantiated declarations too, without
    // type-checking a body for an arbitrary choice of its type parameters.
    for i in 0..nuser {
        let d = st.decls[i];
        if (len(d.nodes) == 0 && len(st.errors) == 0) { gen_syntax(st, gen_parse_decl(st, d, d.name, d.id, 0, true)); };
    };
    let eof = ts[len(ts) - 1];
    if (len(st.errors) > 0) { return { toks: [eof], inserts: [{ at: -1, nodes: st.errors }] }; };
    out += eof;
    { toks: out, inserts: inserts }
};

export { specialize, gen_named_type, GenLibrary, GenericEnv };
