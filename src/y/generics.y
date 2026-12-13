// Monomorphization. Collect declarations before visiting uses (including
// forward references), then parse one ordinary declaration per specialization.
// The instance queue is also the recursion guard: a recursive edge sees the
// name that was assigned before its body was parsed.
import tags from "./tags.y";
import lexer from "./lexer.y";

type GenLibrary = { name: str, tokens: [Tok] };
type GenericEnv = { files: [long], mods: [str], flat: [str], libs: [GenLibrary] };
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

// A function's outer body is the first brace group after its parameters
// that is not a record return type. Nested groups include blocks, tuple
// parameter lists, maps, records and the semicolon in [T; N].
def gen_decl_end(st: GenState, ts: [Tok], p: long, fn: bool) -> long {
    let depth = 0;
    let angles = 0;
    let body = false;
    for i in p..len(ts) - 1 {
        let t = ts[i];
        if (fn && !body && depth == 0 && t.t == K.op) {
            if (t.v == "<") { angles++; }
            else if (t.v == ">" || t.v == ">>" || t.v == ">>>") { angles -= len(t.v); };
        };
        if (t.t != K.punct) { continue; };
        if (t.v == ";" && depth == 0) {
            if (fn) { gen_error(st, t, "expected a generic function body"); };
            return i;
        };
        if (t.v == "(" || t.v == "[" || t.v == "{") {
            if (fn && depth == 0 && angles == 0 && t.v == "{") {
                let prev = ts[i - 1].v;
                body = !(prev == "->" || prev == "|" || prev == "*" || prev == "packed" || ts[i - 2].v == "bits");
            };
            depth++;
        } else if (t.v == ")" || t.v == "]" || t.v == "}") {
            depth--;
            if (body && depth == 0) { return i + 1; };
            if (depth < 0) { break; };
        };
    };
    if (fn || depth != 0) { gen_error(st, ts[p], "unterminated generic declaration"); };
    len(ts) - 1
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
        let end = gen_decl_end(st, ts, start, fn);
        for i in start..end { body += ts[i]; };
        if (is_punct(ts, end, ";")) { end++; };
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
        key += " " + tostring(t.t) + ":" + tostring(len(t.v)) + ":" + t.v;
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
        st.aliases += { k: K.typedef, name: "$arg" + tostring(ix), typ: r.node, line: at.line, col: at.col };
    };
    (scope == "" ? "" : scope + ".") + "$arg" + tostring(ix)
};

def gen_instance(st: GenState, d: GenTemplate, args: [[Tok]], at: Tok, depth: long) -> str {
    if (len(args) != len(d.params)) {
        let noun = len(d.params) == 1 ? " type argument" : " type arguments";
        gen_error(st, at, "generic '" + d.name + "' expects " + tostring(len(d.params)) + noun + ", got " + tostring(len(args)));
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
        st.jobs += { decl: d, name: d.name + "$g" + tostring(ix), args: bindings, at: at, depth: depth };
    };
    d.name + "$g" + tostring(ix)
};

def gen_lookup(st: GenState, scope: str, name: str) -> long {
    for i in 0..len(st.decls) {
        let d = st.decls[i];
        if (d.name == name && d.scope == scope) { return i; };
    };
    -1
};

// Only declared templates consume angle brackets. A comparison, shift,
// literal, or another parser form (e.g. json.decode<T>) keeps its tokens.
def gen_expand(st: GenState, ts: [Tok], lo: long, hi: long, scope: str, depth: long, check_only: bool, out: [Tok]) -> void {
    let p = lo;
    while (p < hi && len(st.errors) == 0) {
        let t = ts[p];
        let q = p;
        if (t.t == K.id && p + 3 < hi && is_op(ts, p + 1, ".") && ts[p + 2].t == K.id) { q += 2; };
        if (t.t != K.id || q + 1 >= hi || !is_op(ts, q + 1, "<") || (p > lo && is_op(ts, p - 1, "."))) {
            out += t; p++; continue;
        };
        let nm = ts[q].v;
        let ns = scope == "" ? gen_scope(st.env, t) : scope;
        if (p != q) { ns = t.v in st.env.flat ? "" : t.v; };
        let ix = gen_lookup(st, ns, nm);
        if (ix < 0 && p == q && ns != "") { ix = gen_lookup(st, "", nm); };
        if (ix < 0) { out += t; p++; continue; };
        let d = st.decls[ix];
        let r = gen_args(st, ts, q + 1, hi);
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
    let inserts: [GenInsert] = [{ at: 0, nodes: st.aliases }];
    for i in nuser..len(st.decls) { inserts += { at: 0, nodes: st.decls[i].nodes }; };
    let start = 0;
    for i in 0..nuser {
        let d = st.decls[i];
        gen_expand(st, ts, start, d.start, "", 0, false, out);
        inserts += { at: len(out), nodes: d.nodes };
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
    if (len(st.errors) > 0) { return { toks: [eof], inserts: [{ at: 0, nodes: st.errors }] }; };
    out += eof;
    { toks: out, inserts: inserts }
};

export { specialize, gen_named_type };
