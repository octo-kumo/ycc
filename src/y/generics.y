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
type GenTemplate = { name: str, scope: str, kind: str, owner: str, library: bool, start: long, end: long,
    params: [str], bounds: [Type], multiple: bool, head: Tok, id: Tok, body: [Tok], nodes: [Node] };
type GenBinding = { param: str, arg: str };
type GenJob = { decl: GenTemplate, name: str, owner_inst: str, opt_bound: bool, args: [GenBinding], at: Tok, depth: long };
type GenState = { env: GenericEnv, decls: [GenTemplate], jobs: [GenJob], aliases: [Node],
    instances: NameIx, arguments: NameIx, locals: [Field], errors: [Node], budget: long };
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
    if (len(st.errors) == 0) { st.errors += { eid: 0, k: K.err, msg: msg, line: t.line, col: t.col }; };
};

// Split a list only at its own commas. In this context >> and >>> close
// nested types; keep any suffix (including = in Box<T>=...) for the caller.
def gen_args(st: GenState, ts: [Tok], open: long, end: long) -> GenArgs {
    let args: [[Tok]] = [];
    let arg: [Tok] = [];
    let depth = 0;
    let brackets = 0;
    let parents = false;
    for i in open + 1..end {
        let t = ts[i];
        if depth == 0 && brackets == 0 && t.v == "extends" && ts[i - 1].v == "}" { parents = true }
        if (t.t == K.punct) {
            if (t.v == "(" || t.v == "[" || t.v == "{") { brackets++; }
            else if (t.v == ")" || t.v == "]" || t.v == "}") { brackets--; };
            if (brackets < 0 || (brackets == 0 && t.v == ";")) { break; };
            if (t.v == "," && depth == 0 && brackets == 0) {
                if parents && another_parent(ts, i) { arg += t; continue }
                parents = false;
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

def gen_parse_params(st: GenState, ts: [Tok], open: long, owner_name: str, params: [str], bounds: [Type]) -> GenArgs {
    let a = gen_args(st, ts, open, len(ts) - 1);
    foreach (arg in a.args) {
        let bound: Type = { k: K.tnone };
        if len(arg) > 2 && is_punct(arg, 1, ":") {
            let tokens = arg[:];
            tokens += { ...ts[open], t: K.eof, v: "" };
            let r = parse_type_full(tokens, 2);
            if type_err(r.node).k == K.err || r.pos != len(arg) {
                gen_error(st, arg[2], "expected a type constraint");
                return a;
            }
            bound = r.node
        }
        bounds += bound;
        if ((len(arg) != 1 && bound.k == K.tnone) || arg[0].t != K.id || arg[0].v in type_word_names()) {
            gen_error(st, ts[open], "expected a type parameter name in '" + owner_name + "'");
            return a;
        };
        let name = arg[0].v;
        if (name in params) { gen_error(st, arg[0], "duplicate type parameter '" + name + "'"); return a; };
        params += name;
    };
    if (len(params) == 0) { gen_error(st, ts[open], "expected a type parameter in '" + owner_name + "'"); };
    a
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
        let is_ctor = fn && p + 3 < len(ts) && ts[p + 1].t == K.id && ts[p + 1].v == "new" && ts[p + 2].t == K.id && is_op(ts, p + 3, "<");
        let is_method = fn && p + 6 < len(ts) && is_punct(ts, p + 1, "(") && ts[p + 2].t == K.id && is_punct(ts, p + 3, ":") && ts[p + 4].t == K.id && is_op(ts, p + 5, "<");
        let is_plain = (fn || (h.t == K.id && h.v == "type")) && ts[p + 1].t == K.id && is_op(ts, p + 2, "<");
        if (!is_ctor && !is_method && !is_plain) {
            p++;
            continue;
        };
        if (is_ctor) {
            let id = ts[p + 2];
            if (braces != 0) { gen_error(st, id, "generic declarations must be at the top level"); return; };
            let scope = lib == "" ? gen_scope(st.env, h) : lib;
            let params: [str] = [];
            let bounds: [Type] = [];
            let a = gen_parse_params(st, ts, p + 3, id.v, params, bounds);
            if (len(st.errors) > 0) { return; };
            let start = a.pos;
            if (a.tail != "" || !is_punct(ts, start, "(")) {
                gen_error(st, id, "expected '(' after generic constructor parameters"); return;
            };
            let end = decl_scan.scan_decl_end(ts, start, "def");
            if (end < 0) { gen_error(st, ts[start], "unterminated generic declaration"); return; };
            if (!is_punct(ts, end - 1, "}")) { gen_error(st, ts[end], "expected a generic constructor body"); return; };
            let body: [Tok] = [];
            for i in start..end { body += ts[i]; };
            if (is_punct(ts, end, ";")) { end++; };
            st.decls += { name: id.v, scope: scope, kind: "ctor", owner: id.v, library: lib != "", start: p, end: end,
                params: params, bounds: bounds, multiple: false, head: h, id: id, body: body, nodes: [] };
            p = end;
            continue;
        };
        if (is_method) {
            let id = ts[p + 4];
            if (braces != 0) { gen_error(st, id, "generic declarations must be at the top level"); return; };
            let scope = lib == "" ? gen_scope(st.env, h) : lib;
            let params: [str] = [];
            let bounds: [Type] = [];
            let a = gen_parse_params(st, ts, p + 5, id.v, params, bounds);
            if (len(st.errors) > 0) { return; };
            let mpos = a.pos;
            if (a.tail != "" || !is_punct(ts, mpos, ")")) {
                gen_error(st, id, "expected ')' after generic receiver type"); return;
            };
            let mtok = ts[mpos + 1];
            let mname = mtok.v;
            if (mtok.t != K.id && mtok.t != K.op) {
                gen_error(st, mtok, "expected method name after generic receiver"); return;
            };
            let start = p + 1;
            let end = decl_scan.scan_decl_end(ts, start, "def");
            if (end < 0) { gen_error(st, ts[start], "unterminated generic declaration"); return; };
            if (!is_punct(ts, end - 1, "}")) { gen_error(st, ts[end], "expected a generic method body"); return; };
            // Replace `Owner<T: Bound, ...>` inside the receiver header with
            // `Owner<T, ...>` so gen_expand expands the receiver cleanly.
            let body: [Tok] = [];
            for i in start..p + 6 { body += ts[i]; };
            for i in 0..len(params) {
                if (i > 0) { body += { ...id, t: K.punct, v: "," }; };
                body += { ...id, t: K.id, v: params[i] };
            };
            body += { ...ts[mpos - 1], t: K.op, v: ">" };
            for i in mpos..end { body += ts[i]; };
            if (is_punct(ts, end, ";")) { end++; };
            st.decls += { name: mname, scope: scope, kind: "method", owner: id.v, library: lib != "", start: p, end: end,
                params: params, bounds: bounds, multiple: false, head: h, id: mtok, body: body, nodes: [] };
            p = end;
            continue;
        };
        let id = ts[p + 1];
        if (braces != 0) { gen_error(st, id, "generic declarations must be at the top level"); return; };
        let scope = lib == "" ? gen_scope(st.env, h) : lib;
        let multiple = false;
        foreach (d in st.decls) {
            if (d.scope == scope && d.name == id.v && d.kind != "ctor" && d.kind != "method") {
                if fn && d.head.v == "def" {
                    multiple = true;
                    d.multiple = true;
                    continue
                }
                gen_error(st, id, "duplicate generic declaration '" + id.v + "'");
                return;
            };
        };
        let params: [str] = [];
        let bounds: [Type] = [];
        let a = gen_parse_params(st, ts, p + 2, id.v, params, bounds);
        if (len(st.errors) > 0) { return; };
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
        st.decls += { name: id.v, scope: scope, kind: fn ? "def" : "type", owner: "", library: lib != "", start: p, end: end,
            params: params, bounds: bounds, multiple: multiple, head: h, id: id, body: body, nodes: [] };
        p = end;
    };
};

// Intern each argument as an ordinary type alias. This lets the parser and
// renamer handle precedence, recursive types and validation even when the
// parameter is unused. Passing T on to another template reuses its alias.
// The argument as the program would write it (types.y spelled).
def gen_spelling(ts: [Tok]) -> str {
    let out = "";
    for t in ts {
        let v = t.v;
        if t.t == K.id {
            for b in gen_bindings { if b.param == v { v = b.arg } }
            v = types.generic_text(v)
        }
        out += v in [",", ":"] ? v + " " : v in ["|", "=>", "->"] ? " " + v + " " : v
    }
    out
}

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
        types.note_generic("$arg" + ix as str, gen_spelling(ts));
        nameix_put(st.arguments, key, ix);
        ts += {...at, t: K.eof, v: ""};
        let r = parse_type_full(ts, 0);
        let bad = type_err(r.node);
        if (bad.k == K.err) { st.errors += bad; return ""; };
        if (r.pos != len(ts) - 1) { gen_error(st, ts[tclamp(ts, r.pos)], "expected a generic type argument"); return ""; };
        st.aliases += { eid: 0, k: K.typedef, name: "$arg" + ix as str, typ: r.node, line: at.line, col: at.col };
    };
    (scope == "" ? "" : scope + ".") + "$arg" + ix as str
};

def gen_instance(st: GenState, d: GenTemplate, args: [[Tok]], at: Tok, depth: long, candidate: bool = false) -> str {
    if (len(args) != len(d.params)) {
        let noun = len(d.params) == 1 ? " type argument" : " type arguments";
        gen_error(st, at, "generic '" + d.name + "' expects " + len(d.params) as str + noun + ", got " + len(args) as str);
        return "";
    };
    // rename.y tells an instance of a std template by its tag.
    let tag = candidate ? "$candidate" : d.library ? "$std" : "$g";
    let key = d.scope + "." + d.name + tag + d.start as str;
    if (d.library) { key += ":" + gen_scope(st.env, at); };
    let bindings: [GenBinding] = [];
    for i in 0..len(args) {
        let arg = gen_argument(st, args[i], at);
        bindings += { param: d.params[i], arg: arg };
        key += ":" + arg;
    };
    let ix = nameix_get(st.instances, key);
    let inst_name = d.name + tag + ix as str;
    if (ix < 0) {
        ix = len(st.jobs);
        inst_name = d.name + tag + ix as str;
        nameix_put(st.instances, key, ix);
        st.budget -= len(d.body);
        if (depth > 64 || st.budget < 0) {
            gen_error(st, at, "generic specialization limit exceeded for '" + d.name + "'");
            return "";
        };
        st.jobs += { decl: d, name: inst_name, owner_inst: inst_name, opt_bound: false, args: bindings, at: at, depth: depth };
        types.note_generic(inst_name, d.name + "<" + join(bindings.map(b => types.generic_text(b.arg)), ", ") + ">");
        if (d.kind == "type") {
            foreach (m in st.decls) {
                if ((m.kind != "ctor" && m.kind != "method") || m.scope != d.scope || m.owner != d.name) { continue; };
                if (len(m.params) != len(bindings)) {
                    gen_error(st, m.id, m.kind + " for '" + d.name + "' expects " + len(d.params) as str + " type parameters, got " + len(m.params) as str);
                    return "";
                };
                let mbind: [GenBinding] = [];
                let stricter = false;
                for mi in 0..len(m.params) {
                    mbind += { param: m.params[mi], arg: bindings[mi].arg };
                    if (m.bounds[mi].k != K.tnone && d.bounds[mi].k == K.tnone) { stricter = true; };
                };
                st.budget -= len(m.body);
                if (st.budget < 0) {
                    gen_error(st, at, "generic specialization limit exceeded for '" + d.name + "'");
                    return "";
                };
                let jname = m.kind == "ctor" ? inst_name : m.name + tag + len(st.jobs) as str;
                st.jobs += { decl: m, name: jname, owner_inst: inst_name, opt_bound: stricter, args: mbind, at: at, depth: depth };
            };
        };
    };
    inst_name
};

def gen_lookup(st: GenState, scope: str, name: str) -> long {
    for i in 0..len(st.decls) {
        let d = st.decls[i];
        if (d.kind != "ctor" && d.kind != "method" && d.name == name && d.scope == scope) { return i; };
    };
    -1
};

// The enum of a bare case: `Color` in `Color.Red`, `m.Color` in `m.Color.Red`.
def gen_enum(ts: [Tok], owner: Node) -> Type {
    let module = "";
    let name = "";
    if owner.k == K.id { name = (owner as Leaf).v }
    else if owner.k == K.dot && (owner as Dot).obj.k == K.id { module = ((owner as Dot).obj as Leaf).v + "."; name = (owner as Dot).key }
    if name != "" {
        for i in 1..len(ts) { if ts[i].v == name && ts[i - 1].v == "enum" && ts[i].t == K.id { return { k: K.tname, name: module + name } } }
    }
    { k: K.tnone }
}

// Infer at the same point as explicit specialization. A missing argument
// stays unknown until all parameters have contributed their constraints.
// The bracket that closes the group around the token i, at most `end`.
def gen_close(ts: [Tok], i: long, end: long) -> long {
    let depth = 0;
    while i < end {
        if is_punct(ts, i, "(") || is_punct(ts, i, "[") || is_punct(ts, i, "{") { depth++ }
        else if is_punct(ts, i, ")") || is_punct(ts, i, "]") || is_punct(ts, i, "}") {
            if depth == 0 { return i }
            depth--
        }
        i++
    }
    end
}

// Whether `before` is inside the function the parameter at i belongs to.
def gen_param_seen(ts: [Tok], i: long, before: long) -> bool {
    let p = gen_close(ts, i, before) + 1;
    // a method's or an operator's own list follows its receiver
    if p < before && (ts[p].t == K.id || ts[p].t == K.op) && is_punct(ts, p + 1, "(") { p = gen_close(ts, p + 2, before) + 1 }
    if p >= before { return true }
    if is_op(ts, p, "->") { p = parse_type_full(ts, p + 1).pos }
    let arrow = is_op(ts, p, "=>");
    if arrow { p++ }
    if is_punct(ts, p, "{") { return gen_close(ts, p + 1, before) >= before }
    if !arrow { return true }
    let end = gen_close(ts, p, before);
    let depth = 0;
    for j in p..end {
        if is_punct(ts, j, "(") || is_punct(ts, j, "[") || is_punct(ts, j, "{") { depth++ }
        else if is_punct(ts, j, ")") || is_punct(ts, j, "]") || is_punct(ts, j, "}") { depth-- }
        else if depth == 0 && (is_punct(ts, j, ";") || is_punct(ts, j, ",") || (j > p && ts[j].newline && ts[j].t != K.op)) { return false }
    }
    end >= before
}

// The result of an operator the program defines for these operands.
def gen_operator(ts: [Tok], op: str, l: Type, r: Type) -> Type {
    for i in 6..len(ts) - 1 {
        if ts[i].t != K.op || ts[i].v != op || !is_punct(ts, i - 1, ")") || !is_punct(ts, i + 1, "(") { continue }
        let at = is_punct(ts, i - 3, ":") ? i - 2 : i - 4;
        if at < 4 || ts[at - 3].v != "(" || ts[at - 4].v != "def" { continue }
        let left = parse_type_full(ts, at).node;
        let right = parse_type_full(ts, i + 4);
        if !types.teq(left, l) || !types.teq(right.node, r) { continue }
        if is_op(ts, right.pos + 1, "->") { return parse_type_full(ts, right.pos + 2).node }
        return left.k == K.tname ? left : right.node
    }
    { k: K.tnone }
}

def gen_unfold_type(st: GenState, ts: [Tok], t: Type) -> Type {
    let cur = t;
    let seen: [str] = [];
    let limit = len(ts) + len(st.jobs) + 64;
    for _ in 0..limit {
        let u = gen_unfold_alias(st, cur);
        if (u.k != K.tname) { return u; };
        let nm = (u as TName).name;
        let cyc = false;
        for sn in seen { if (sn == nm) { cyc = true; break; }; };
        if (cyc) { return u; };
        seen += nm;
        let stepped = false;
        for i in 1..len(ts) - 2 {
            if (ts[i - 1].v == "type" && ts[i].t == K.id && ts[i].v == nm && is_op(ts, i + 1, "=")) {
                if ((i >= 2 && ts[i - 2].v == "distinct") || (i + 2 < len(ts) && ts[i + 2].v == "distinct")) { return u; };
                let at = i + 2;
                if (at + 1 < len(ts) && ts[at].t == K.id && is_op(ts, at + 1, "<") && gen_lookup(st, gen_scope(st.env, ts[at]), ts[at].v) >= 0) {
                    let end = gen_args(st, ts, at + 1, len(ts) - 1);
                    let alias: [Tok] = [];
                    gen_expand(st, ts, at, end.pos, "", 1, false, alias);
                    alias += ts[len(ts) - 1];
                    let ep = parse_type_full(alias, 0);
                    if (type_err(ep.node).k != K.err) {
                        cur = ep.node;
                        stepped = true;
                        break;
                    };
                };
                if (at + 2 < len(ts) && ts[at].v == "readonly" && ts[at + 1].t == K.id && is_op(ts, at + 2, "<") && gen_lookup(st, gen_scope(st.env, ts[at + 1]), ts[at + 1].v) >= 0) {
                    let end = gen_args(st, ts, at + 2, len(ts) - 1);
                    let alias: [Tok] = [];
                    gen_expand(st, ts, at + 1, end.pos, "", 1, false, alias);
                    alias += ts[len(ts) - 1];
                    let ep = parse_type_full(alias, 0);
                    if (type_err(ep.node).k != K.err) {
                        cur = { k: K.treadonly, of: ep.node };
                        stepped = true;
                        break;
                    };
                };
                let parsed = parse_type_full(ts, at);
                if (parsed.node.k == K.tdistinct) { return u; };
                cur = parsed.node;
                stepped = true;
                break;
            };
        };
        if (!stepped) {
            for job in st.jobs {
                if (job.name == nm && job.decl.kind == "type") {
                    if (job.decl.head.v == "distinct") { return u; };
                    let jbody = job.decl.body;
                    let eq = 0;
                    while (eq < len(jbody) && !is_op(jbody, eq, "=")) { eq++; };
                    if (eq + 1 < len(jbody)) {
                        if (jbody[eq + 1].v == "distinct") { return u; };
                        let saved_b = gen_bindings;
                        gen_bindings = job.args;
                        let parsed = parse_type_full(jbody, eq + 1);
                        gen_bindings = saved_b;
                        if (parsed.node.k == K.tdistinct) { return u; };
                        if (type_err(parsed.node).k != K.err) {
                            cur = parsed.node;
                            stepped = true;
                        };
                    };
                    break;
                };
            };
        };
        if (!stepped) { return u; };
    };
    cur
};

def gen_unwrap_ro(st: GenState, ts: [Tok], t: Type) -> Type {
    let cur = t;
    for _ in 0..16 {
        cur = gen_unfold_type(st, ts, cur);
        if (cur.k == K.treadonly) { cur = (cur as TOf).of; }
        else { break; };
    };
    cur
};

def gen_mentions_param(st: GenState, ts: [Tok], t: Type, params: [str], depth: long) -> bool {
    if (depth > 16 || t.k == K.tnone || t.k == K.err) { return false; };
    if (t.k == K.tname) {
        let nm = (t as TName).name;
        if (gen_param_index(params, nm) >= 0) { return true; };
        let u = gen_unfold_type(st, ts, t);
        if (u.k != K.tname) { return self(st, ts, u, params, depth + 1); };
        return false;
    };
    if (t.k == K.topt || t.k == K.tarr || t.k == K.tset || t.k == K.treadonly) {
        return self(st, ts, (t as TOf).of, params, depth + 1);
    };
    if (t.k == K.tarrfix || t.k == K.tview) { return self(st, ts, (t as TFix).of, params, depth + 1); };
    if (t.k == K.tmap) {
        let mp = t as TMap;
        return self(st, ts, mp.key, params, depth + 1) || self(st, ts, mp.of, params, depth + 1);
    };
    if (t.k == K.tptr || t.k == K.tmmio) { return self(st, ts, (t as TPtr).to, params, depth + 1); };
    if (t.k == K.trec) {
        for f in (t as TRec).fields {
            if (self(st, ts, f.typ, params, depth + 1)) { return true; };
        };
        return false;
    };
    if (t.k == K.tunion) {
        for ut in (t as TList).ts {
            if (self(st, ts, ut, params, depth + 1)) { return true; };
        };
        return false;
    };
    if (t.k == K.tfunc) {
        let fn = t as TFunc;
        for at in fn.args {
            if (self(st, ts, at, params, depth + 1)) { return true; };
        };
        return self(st, ts, fn.ret, params, depth + 1);
    };
    false
};

def gen_is_int_lit(n: Node) -> bool {
    n.k == K.num || (n.k == K.un && (n as Un).op == "-" && (n as Un).e.k == K.num)
};

def gen_pat_end(ts: [Tok], lo: long, hi: long) -> long {
    let d = 0;
    for k in lo..hi {
        if (is_punct(ts, k, "(") || is_punct(ts, k, "[") || is_punct(ts, k, "{")) { d++; }
        else if (is_punct(ts, k, ")") || is_punct(ts, k, "]") || is_punct(ts, k, "}")) { if (d > 0) { d--; }; }
        else if (d == 0 && ts[k].v == "if") { return k; };
    };
    hi
};

def gen_pat_binds(ts: [Tok], lo: long, hi: long, name: str) -> bool {
    let end = gen_pat_end(ts, lo, hi);
    for k in lo..end {
        if (ts[k].t == K.id && ts[k].v == name) {
            if (k > 0 && is_op(ts, k - 1, ".")) { continue; };
            if (k + 1 < end && (is_punct(ts, k + 1, "(") || is_punct(ts, k + 1, ":"))) { continue; };
            return true;
        };
    };
    false
};

def gen_arrow_seen(ts: [Tok], arrow_pos: long, before: long) -> bool {
    let p = arrow_pos + 1;
    if (p > before) { return false; };
    if (p < before && is_punct(ts, p, "{")) { return gen_close(ts, p + 1, before) >= before; };
    let depth = 0;
    for j in p..before {
        if (is_punct(ts, j, "(") || is_punct(ts, j, "[") || is_punct(ts, j, "{")) { depth++; }
        else if (is_punct(ts, j, ")") || is_punct(ts, j, "]") || is_punct(ts, j, "}")) {
            if (depth == 0) { return false; };
            depth--;
        } else if (depth == 0 && (is_punct(ts, j, ";") || is_punct(ts, j, ","))) {
            return false;
        };
    };
    true
};

def gen_if_let_in_then(ts: [Tok], eq_pos: long, before: long) -> bool {
    let p = eq_pos + 1;
    let d = 0;
    while (p < before) {
        if (d == 0 && is_punct(ts, p, "{")) {
            let cl = gen_close(ts, p + 1, before);
            if (cl >= before) { return true; };
            p = cl + 1;
            // After the `then` block closes, `if let` binding is out of scope
            if (p < len(ts) && ts[p].v == "else") { return false; };
            return false;
        };
        if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
        else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) {
            if (d == 0) { return false; };
            d--;
        } else if (d == 0 && is_punct(ts, p, ";")) {
            return false;
        };
        p++;
    };
    false
};

def gen_after_init(ts: [Tok], eq_pos: long, before: long) -> bool {
    let p = eq_pos + 1;
    let d = 0;
    while (p < before) {
        if (d == 0 && is_punct(ts, p, ";")) { return true; };
        if (d == 0 && p > eq_pos + 1 && ts[p].newline) {
            let prev = ts[p - 1];
            let cur = ts[p];
            let prev_cont = prev.t == K.op || is_punct(ts, p - 1, ",") || is_punct(ts, p - 1, "(") || is_punct(ts, p - 1, "[") || is_punct(ts, p - 1, "{") || is_punct(ts, p - 1, ".");
            let cur_cont = cur.t == K.op || is_punct(ts, p, ".") || is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}") || cur.v == "else";
            if (!prev_cont && !cur_cont) { return true; };
        };
        if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
        else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) {
            if (d == 0) { return true; };
            d--;
        };
        p++;
    };
    if (d == 0 && before > eq_pos + 1 && before < len(ts) && ts[before].newline) {
        let prev = ts[before - 1];
        let cur = ts[before];
        let prev_cont = prev.t == K.op || is_punct(ts, before - 1, ",") || is_punct(ts, before - 1, "(") || is_punct(ts, before - 1, "[") || is_punct(ts, before - 1, "{") || is_punct(ts, before - 1, ".");
        let cur_cont = cur.t == K.op || is_punct(ts, before, ".") || is_punct(ts, before, "(") || is_punct(ts, before, "[") || is_punct(ts, before, ")") || is_punct(ts, before, "]") || is_punct(ts, before, "}") || cur.v == "else";
        if (!prev_cont && !cur_cont) { return true; };
    };
    false
};

def gen_decl_eq_pos(ts: [Tok], name_pos: long, before: long) -> long {
    let p = name_pos + 1;
    if (p < before && is_op(ts, p, "=")) { return p; };
    if (p < before && is_punct(ts, p, ":")) {
        let tr = parse_type_full(ts, p + 1);
        if (tr.pos < before && is_op(ts, tr.pos, "=")) { return tr.pos; };
    };
    -1
};

def gen_is_toplevel(ts: [Tok], pos: long) -> bool {
    let f = import_file(ts[pos].line);
    let d = 0;
    for k in 0..pos {
        if (import_file(ts[k].line) != f) { continue; };
        if (is_punct(ts, k, "{")) { d++; }
        else if (is_punct(ts, k, "}") && d > 0) { d--; };
    };
    d == 0
};

def gen_is_bound(st: GenState, ts: [Tok], before: long, name: str, arg_line: long) -> bool {
    gen_is_bound_after(st, ts, before, name, arg_line, 0)
};

def gen_is_bound_after(st: GenState, ts: [Tok], before: long, name: str, arg_line: long, after_line: long) -> bool {
    for local in st.locals { if (name == local.name) { return true; }; };
    let braces = 0;
    let i = before - 1;
    while (i > 0) {
        if (is_punct(ts, i, "}")) { braces++; }
        else if (is_punct(ts, i, "{") && braces > 0) { braces--; }
        else if (braces == 0 && import_file(ts[i].line) == import_file(arg_line)) {
            if (ts[i].t == K.id && ts[i].v == name) {
                let decl = ts[i - 1].v == "let" || ts[i - 1].v == "const";
                if (is_punct(ts, i + 1, ":") && ((ts[i - 1].v == "(" || ts[i - 1].v == ",") && gen_param_seen(ts, i, before))) { return true; };
                if (decl && (after_line == 0 || ts[i].line > after_line || arg_line < after_line || !gen_is_toplevel(ts, i)) && (is_punct(ts, i + 1, ":") || is_op(ts, i + 1, "="))) {
                    let eq = gen_decl_eq_pos(ts, i, before);
                    if (eq < 0 || gen_after_init(ts, eq, before)) { return true; };
                };
                let is_loop = (ts[i - 1].v == "for" || (ts[i - 1].v == "(" && i >= 2 && ts[i - 2].v == "foreach")) && i + 2 < len(ts) && ts[i + 1].v == "in";
                if (is_loop) { return true; };
                if (ts[i - 1].v == "," && i >= 3 && ts[i - 3].v == "for" && i + 2 < len(ts) && ts[i + 1].v == "in") { return true; };
            } else if (is_op(ts, i, "=")) {
                // Check `let <pattern> = ...` / `if let <pattern> = ...` / `while let <pattern> = ...` / `const <pattern> = ...`
                let k = i - 1;
                let d = 0;
                while (k >= 0) {
                    if (is_punct(ts, k, ")") || is_punct(ts, k, "}") || is_punct(ts, k, "]")) { d++; }
                    else if (is_punct(ts, k, "(") || is_punct(ts, k, "{") || is_punct(ts, k, "[")) {
                        if (d == 0) { break; };
                        d--;
                    } else if (d == 0 && (ts[k].v == "let" || ts[k].v == "const")) {
                        if ((after_line == 0 || ts[k].line > after_line || arg_line < after_line || !gen_is_toplevel(ts, k)) && gen_pat_binds(ts, k + 1, i, name)) {
                            let is_if_let = k > 0 && ts[k].v == "let" && (ts[k - 1].v == "if" || ts[k - 1].v == "while");
                            if (is_if_let) {
                                if (gen_if_let_in_then(ts, i, before)) { return true; };
                            } else {
                                if (gen_after_init(ts, i, before)) { return true; };
                            };
                        };
                        break;
                    } else if (d == 0 && (is_punct(ts, k, ";") || is_op(ts, k, "=") || is_op(ts, k, "=>"))) {
                        break;
                    };
                    k--;
                };
            } else if (ts[i].v == "if") {
                // Match arm guard `<pat> if <guard> => ...` when `before` lies in `<guard>`
                let fwd = before;
                let fd = 0;
                let in_guard = false;
                while (fwd < len(ts)) {
                    if (is_punct(ts, fwd, "(") || is_punct(ts, fwd, "[") || is_punct(ts, fwd, "{")) { fd++; }
                    else if (is_punct(ts, fwd, ")") || is_punct(ts, fwd, "]") || is_punct(ts, fwd, "}")) {
                        if (fd == 0) { break; };
                        fd--;
                    } else if (fd == 0 && is_op(ts, fwd, "=>")) { in_guard = true; break; }
                    else if (fd == 0 && (is_punct(ts, fwd, ";") || is_punct(ts, fwd, ","))) { break; };
                    fwd++;
                };
                if (in_guard) {
                    let k = i - 1;
                    let d = 0;
                    while (k >= 0) {
                        if (is_punct(ts, k, ")") || is_punct(ts, k, "}") || is_punct(ts, k, "]")) { d++; }
                        else if (is_punct(ts, k, "(") || is_punct(ts, k, "{") || is_punct(ts, k, "[")) {
                            if (d == 0) { break; };
                            d--;
                        } else if (d == 0 && (is_punct(ts, k, ",") || is_punct(ts, k, ";") || is_op(ts, k, "=>"))) {
                            break;
                        };
                        k--;
                    };
                    if (gen_pat_binds(ts, k + 1, i, name)) { return true; };
                };
            } else if (is_op(ts, i, "=>") && gen_arrow_seen(ts, i, before)) {
                // Check match arm `<pattern> => ...` or unannotated lambda `name => ...`
                let k = i - 1;
                let d = 0;
                while (k >= 0) {
                    if (is_punct(ts, k, ")") || is_punct(ts, k, "}") || is_punct(ts, k, "]")) { d++; }
                    else if (is_punct(ts, k, "(") || is_punct(ts, k, "{") || is_punct(ts, k, "[")) {
                        if (d == 0) { break; };
                        d--;
                    } else if (d == 0 && (is_punct(ts, k, ",") || is_punct(ts, k, ";") || is_punct(ts, k, ":") || is_op(ts, k, "=") || is_op(ts, k, "=>"))) {
                        break;
                    };
                    k--;
                };
                if (gen_pat_binds(ts, k + 1, i, name)) { return true; };
            };
        };
        i--;
    };
    false
};

def gen_skip_default(ts: [Tok], j: long) -> long {
    let d = 0;
    while (j < len(ts)) {
        if (is_punct(ts, j, "(") || is_punct(ts, j, "[") || is_punct(ts, j, "{")) { d++; }
        else if (is_punct(ts, j, ")") || is_punct(ts, j, "]") || is_punct(ts, j, "}")) {
            if (d == 0) { break; };
            d--;
        } else if (d == 0 && is_punct(ts, j, ",")) { break; };
        j++;
    };
    j
};

def gen_def_info(ts: [Tok], i: long) -> { pnames: [str], ptypes: [Type], opt: [bool], after: long } {
    let pnames: [str] = [];
    let ptypes: [Type] = [];
    let opt: [bool] = [];
    let j = i + 2;
    while (j < len(ts) && !is_punct(ts, j, ")")) {
        if (ts[j].t == K.id && is_op(ts, j + 1, "?") && is_punct(ts, j + 2, ":")) {
            let pn = ts[j].v;
            let tr = parse_type_full(ts, j + 3);
            pnames += pn;
            ptypes += tr.node;
            opt += true;
            j = tr.pos;
        } else if (ts[j].t == K.id && is_punct(ts, j + 1, ":")) {
            let pn = ts[j].v;
            let tr = parse_type_full(ts, j + 2);
            pnames += pn;
            ptypes += tr.node;
            j = tr.pos;
            if (is_op(ts, j, "=")) {
                opt += true;
                j = gen_skip_default(ts, j + 1);
            } else {
                opt += false;
            };
        } else if (ts[j].t == K.id && is_op(ts, j + 1, "=")) {
            let pn = ts[j].v;
            let de = parse_expr(ts, j + 2);
            pnames += pn;
            ptypes += litt.lit_type(de.node);
            opt += true;
            j = gen_skip_default(ts, j + 2);
        } else {
            j++;
        };
        if (is_punct(ts, j, ",")) { j++; };
    };
    if (j < len(ts) && is_punct(ts, j, ")")) { j++; };
    { pnames, ptypes, opt, after: j }
};

def gen_param_index(params: [str], nm: str) -> long {
    for i in 0..len(params) { if (params[i] == nm) { return i; }; };
    -1
};

def gen_bind_param(st: GenState, ts: [Tok], pt: Type, at: Type, params: [str], bound: [Type], arg_node: Node) -> bool {
    if (pt.k == K.tname) {
        let ti = gen_param_index(params, (pt as TName).name);
        if (ti >= 0) {
            if (at.k == K.tnone) { return true; };
            if (bound[ti].k == K.tnone) {
                bound[ti] = at;
                return true;
            };
            let ub = gen_unfold_type(st, ts, bound[ti]);
            let ua = gen_unfold_type(st, ts, at);
            return types.teq(ub, ua);
        };
        if (at.k != K.tnone) {
            let upt = gen_unfold_type(st, ts, pt);
            let uat = gen_unfold_type(st, ts, at);
            return types.accepts(uat, upt) || (uat.k == K.tlong && gen_is_int_lit(arg_node) && types.is_num_kind(upt));
        };
        return true;
    };
    if (at.k == K.tnone) { return true; };
    let uat = gen_unfold_type(st, ts, at);
    if (pt.k == K.topt && uat.k == K.topt) {
        return self(st, ts, (pt as TOf).of, (uat as TOf).of, params, bound, arg_node);
    };
    if (pt.k == K.tarr && uat.k == K.tarr) {
        return self(st, ts, (pt as TOf).of, (uat as TOf).of, params, bound, arg_node);
    };
    if (pt.k == K.tset && uat.k == K.tset) {
        return self(st, ts, (pt as TOf).of, (uat as TOf).of, params, bound, arg_node);
    };
    if (pt.k == K.treadonly) {
        let inner_at = uat.k == K.treadonly ? (uat as TOf).of : uat;
        return self(st, ts, (pt as TOf).of, inner_at, params, bound, arg_node);
    };
    if (pt.k == uat.k && pt.k in [K.tarrfix, K.tview]) {
        let pf = pt as TFix;
        let af = uat as TFix;
        return pf.n == af.n && self(st, ts, pf.of, af.of, params, bound, arg_node);
    };
    if (pt.k == K.tarrfix && uat.k == K.tarr && arg_node.k == K.array) {
        let pf = pt as TFix;
        return len((arg_node as ArrLit).elems) == pf.n && self(st, ts, pf.of, (uat as TOf).of, params, bound, arg_node);
    };
    if (pt.k == uat.k && pt.k in [K.tptr, K.tmmio]) {
        return self(st, ts, (pt as TPtr).to, (uat as TPtr).to, params, bound, arg_node);
    };
    if (pt.k == K.tmap && uat.k == K.tmap) {
        return self(st, ts, (pt as TMap).key, (uat as TMap).key, params, bound, arg_node) &&
            self(st, ts, (pt as TMap).of, (uat as TMap).of, params, bound, arg_node);
    };
    if (pt.k == K.trec && uat.k == K.trec) {
        let pfs = (pt as TRec).fields;
        let afs = (uat as TRec).fields;
        for pf in pfs {
            let found_f = false;
            for af in afs {
                if (af.name == pf.name) {
                    found_f = true;
                    if (!self(st, ts, pf.typ, af.typ, params, bound, arg_node)) { return false; };
                    break;
                };
            };
            if (!found_f && !pf.opt) { return false; };
        };
        return true;
    };
    if (pt.k == K.tfunc && uat.k == K.tfunc) {
        let pfn = pt as TFunc;
        let afn = uat as TFunc;
        if (len(pfn.args) != len(afn.args)) { return false; };
        for fi in 0..len(pfn.args) {
            if (!self(st, ts, pfn.args[fi], afn.args[fi], params, bound, arg_node)) { return false; };
        };
        if (pfn.ret.k == K.tvoid) { return true; };
        return self(st, ts, pfn.ret, afn.ret, params, bound, arg_node);
    };
    if (pt.k == K.tunion) {
        let pus = (pt as TList).ts;
        if (uat.k == K.tunion) {
            let aus = (uat as TList).ts;
            if (len(pus) != len(aus)) { return false; };
            let used_p: [bool] = [];
            let used_a: [bool] = [];
            for _ in 0..len(pus) { used_p += false; used_a += false; };
            // First match concrete (non-parametric) formal union members
            for pi in 0..len(pus) {
                let sub_m = gen_subst_params(st, pus[pi], params, bound);
                if (!sub_m.ok) { continue; };
                let upm = gen_unfold_type(st, ts, sub_m.typ);
                let hit = -1;
                for ai in 0..len(aus) {
                    if (used_a[ai]) { continue; };
                    if (types.teq(gen_unfold_type(st, ts, aus[ai]), upm)) { hit = ai; break; };
                };
                if (hit < 0) {
                    for ai in 0..len(aus) {
                        if (used_a[ai]) { continue; };
                        if (types.accepts(gen_unfold_type(st, ts, aus[ai]), upm)) { hit = ai; break; };
                    };
                };
                if (hit < 0) { return false; };
                used_p[pi] = true;
                used_a[hit] = true;
            };
            // Then match remaining parametric formal members against remaining actual members
            for pi in 0..len(pus) {
                if (used_p[pi]) { continue; };
                let hit = -1;
                let best_b: [Type] = [];
                for ai in 0..len(aus) {
                    if (used_a[ai]) { continue; };
                    let trial: [Type] = bound[:];
                    if (self(st, ts, pus[pi], aus[ai], params, trial, arg_node)) {
                        hit = ai;
                        best_b = trial;
                        break;
                    };
                };
                if (hit < 0) { return false; };
                used_p[pi] = true;
                used_a[hit] = true;
                for bi in 0..len(bound) { bound[bi] = best_b[bi]; };
            };
            return true;
        };
        // Non-union actual passed to union formal (e.g. `42` -> `T | str`):
        // first check concrete non-parametric members, then unique parametric member.
        for pm in pus {
            let sub_m = gen_subst_params(st, pm, params, bound);
            if (sub_m.ok) {
                let upm = gen_unfold_type(st, ts, sub_m.typ);
                if (types.teq(uat, upm) || (uat.k == K.tlong && gen_is_int_lit(arg_node) && types.is_num_kind(upm))) {
                    return true;
                };
            };
        };
        let matched = -1;
        let best_bound: [Type] = [];
        for ui in 0..len(pus) {
            if (!gen_mentions_param(st, ts, pus[ui], params, 0)) { continue; };
            let trial: [Type] = bound[:];
            if (self(st, ts, pus[ui], uat, params, trial, arg_node)) {
                if (matched >= 0) { return false; };
                matched = ui;
                best_bound = trial;
            };
        };
        if (matched >= 0) {
            for bi in 0..len(bound) { bound[bi] = best_bound[bi]; };
            return true;
        };
        return false;
    };
    let upt = gen_unfold_type(st, ts, pt);
    types.accepts(uat, upt) || (uat.k == K.tlong && gen_is_int_lit(arg_node) && types.is_num_kind(upt))
};

type GenSubst = { ok: bool, typ: Type };

def gen_subst_params(st: GenState, t: Type, params: [str], bound: [Type]) -> GenSubst {
    if (t.k == K.err || t.k == K.tnone) { return { ok: false, typ: { k: K.tnone } }; };
    if (t.k == K.tname) {
        let nm = (t as TName).name;
        let ti = gen_param_index(params, nm);
        if (ti >= 0) {
            if (bound[ti].k != K.tnone) { return { ok: true, typ: bound[ti] }; };
            return { ok: false, typ: { k: K.tnone } };
        };
        // Reject unexpanded generic type template names (e.g. Box from Box<T>)
        for d in st.decls {
            if (d.name == nm && d.kind == "type") { return { ok: false, typ: { k: K.tnone } }; };
        };
        return { ok: true, typ: t };
    };
    if (t.k == K.topt || t.k == K.tarr || t.k == K.tset || t.k == K.treadonly) {
        let r = self(st, (t as TOf).of, params, bound);
        if (!r.ok) { return { ok: false, typ: { k: K.tnone } }; };
        return { ok: true, typ: { k: t.k, of: r.typ } };
    };
    if (t.k == K.tarrfix || t.k == K.tview) {
        let fx = t as TFix;
        let r = self(st, fx.of, params, bound);
        if (!r.ok) { return { ok: false, typ: { k: K.tnone } }; };
        return { ok: true, typ: { k: t.k, n: fx.n, of: r.typ } };
    };
    if (t.k == K.tmap) {
        let mp = t as TMap;
        let rk = self(st, mp.key, params, bound);
        let rv = self(st, mp.of, params, bound);
        if (!rk.ok || !rv.ok) { return { ok: false, typ: { k: K.tnone } }; };
        return { ok: true, typ: { k: K.tmap, key: rk.typ, of: rv.typ } };
    };
    if (t.k == K.tptr || t.k == K.tmmio) {
        let r = self(st, (t as TPtr).to, params, bound);
        if (!r.ok) { return { ok: false, typ: { k: K.tnone } }; };
        return { ok: true, typ: { k: t.k, to: r.typ } };
    };
    if (t.k == K.trec) {
        let nf: [Field] = [];
        for f in (t as TRec).fields {
            let rf = self(st, f.typ, params, bound);
            if (!rf.ok) { return { ok: false, typ: { k: K.tnone } }; };
            nf += { ...f, typ: rf.typ };
        };
        return { ok: true, typ: { k: K.trec, fields: nf } };
    };
    if (t.k == K.tunion) {
        let nts: [Type] = [];
        for ut in (t as TList).ts {
            let ru = self(st, ut, params, bound);
            if (!ru.ok) { return { ok: false, typ: { k: K.tnone } }; };
            nts += ru.typ;
        };
        return { ok: true, typ: { k: K.tunion, ts: nts } };
    };
    if (t.k == K.tfunc) {
        let fn = t as TFunc;
        let nargs: [Type] = [];
        for at in fn.args {
            let ra = self(st, at, params, bound);
            if (!ra.ok) { return { ok: false, typ: { k: K.tnone } }; };
            nargs += ra.typ;
        };
        let rr = self(st, fn.ret, params, bound);
        if (!rr.ok) { return { ok: false, typ: { k: K.tnone } }; };
        return { ok: true, typ: { k: K.tfunc, args: nargs, ret: rr.typ, eff: fn.eff } };
    };
    { ok: true, typ: t }
};

def gen_generic_def_ret(st: GenState, ts: [Tok], before: long, c: Call, name: str, arg_ts: [Type], depth: long) -> Type {
    let sc = gen_scope(st.env, ts[before]);
    let scoped_cands: [long] = [];
    let global_cands: [long] = [];
    for di in 0..len(st.decls) {
        let d = st.decls[di];
        if (d.name != name || d.head.v != "def" || d.kind == "ctor" || d.kind == "method") { continue; };
        if (sc != "" && d.scope == sc) { scoped_cands += di; }
        else if (d.scope == "") { global_cands += di; };
    };
    let dcands = len(scoped_cands) > 0 ? scoped_cands : global_cands;
    if (len(dcands) == 0) { return { k: K.tnone }; };
    let best_cost = 2147483647;
    let best_results: [Type] = [];
    for di in dcands {
        let d = st.decls[di];
        let body = d.body;
        let open = 0;
        while (open < len(body) && !is_punct(body, open, "(")) { open++; };
        if (open >= len(body)) { continue; };
        let saved = gen_bindings;
        gen_bindings = [];
        let info = gen_def_info(body, open - 1);
        gen_bindings = saved;
        let np = len(info.pnames);
        let na = len(c.args);
        if (na > np) { continue; };
        let slots: [long] = [];
        for _ in 0..np { slots += -1; };
        let map_ok = true;
        for k in 0..na {
            let slot = k;
            if (len(c.names) > k && c.names[k] != "") {
                let lbl = c.names[k];
                slot = -1;
                for pi in 0..np { if (info.pnames[pi] == lbl) { slot = pi; break; }; };
                if (slot < 0) { map_ok = false; break; };
            };
            if (slot >= np || slots[slot] >= 0) { map_ok = false; break; };
            slots[slot] = k;
        };
        if (!map_ok) { continue; };
        for pi in 0..np {
            if (slots[pi] < 0 && !info.opt[pi]) { map_ok = false; break; };
        };
        if (!map_ok) { continue; };
        let bound: [Type] = [];
        for _ in 0..len(d.params) { bound += { k: K.tnone }; };
        let bind_ok = true;
        let all_args_known = true;
        for pi in 0..np {
            let ai = slots[pi];
            if (ai < 0) { continue; };
            if (arg_ts[ai].k == K.tnone) { all_args_known = false; continue; };
            if (!gen_bind_param(st, ts, info.ptypes[pi], arg_ts[ai], d.params, bound, c.args[ai])) {
                bind_ok = false;
                break;
            };
        };
        if (!bind_ok) { continue; };
        // Pass 2: infer remaining type params from untyped lambda arguments
        if (!all_args_known) {
            for pi in 0..np {
                let ai = slots[pi];
                if (ai < 0 || arg_ts[ai].k != K.tnone || c.args[ai].k != K.func) { continue; };
                let fpt = gen_unfold_type(st, ts, info.ptypes[pi]);
                if (fpt.k != K.tfunc) { continue; };
                let fn_pt = fpt as TFunc;
                let lf = c.args[ai] as Func;
                let fn_locals: [Field] = [];
                for k in 0..len(lf.params) {
                    let pt: Type = { k: K.tnone };
                    if (k < len(lf.ptypes) && lf.ptypes[k].k != K.tnone) { pt = lf.ptypes[k]; }
                    else if (k < len(fn_pt.args)) {
                        let sp = gen_subst_params(st, fn_pt.args[k], d.params, bound);
                        if (sp.ok) { pt = sp.typ; };
                    };
                    if (pt.k != K.tnone) { fn_locals += { name: lf.params[k], opt: false, typ: pt }; };
                };
                for loc in st.locals { fn_locals += loc; };
                let lret = if (lf.ret.k != K.tnone) { lf.ret } else { gen_actual({ ...st, locals: fn_locals }, ts, before, lf.body, depth + 1) };
                if (lret.k != K.tnone && fn_pt.ret.k != K.tvoid) {
                    let trial: [Type] = bound[:];
                    if (gen_bind_param(st, ts, fn_pt.ret, lret, d.params, trial, lf.body)) {
                        for bi in 0..len(bound) { bound[bi] = trial[bi]; };
                    };
                };
            };
        };
        if (bind_ok && all_args_known) {
            for bi in 0..len(bound) {
                if (bound[bi].k == K.tnone) { bind_ok = false; break; };
            };
        };
        if (!bind_ok) { continue; };
        let j = info.after;
        if (j + 1 >= len(body) || !is_op(body, j, "->")) { continue; };
        let saved2 = gen_bindings;
        gen_bindings = [];
        let ret_p = parse_type_full(body, j + 1);
        gen_bindings = saved2;
        if (type_err(ret_p.node).k == K.err) { continue; };
        let sub: GenSubst = { ok: false, typ: { k: K.tnone } };
        if (ret_p.pos < len(body) && is_op(body, ret_p.pos, "<")) {
            let rstart = j + 1;
            let rend = rstart;
            let rd = 0;
            while (rend < len(body)) {
                if (rd == 0 && (is_punct(body, rend, "{") || is_punct(body, rend, ";") || is_op(body, rend, "=>"))) {
                    if (!is_punct(body, rend, "{") || rend > rstart) { break; };
                };
                if (is_punct(body, rend, "(") || is_punct(body, rend, "[") || is_punct(body, rend, "{")) { rd++; }
                else if (is_punct(body, rend, ")") || is_punct(body, rend, "]") || is_punct(body, rend, "}")) { if (rd > 0) { rd--; }; };
                rend++;
            };
            let all_sub_ok = true;
            let rtoks: [Tok] = [];
            for rk in rstart..rend {
                let tk = body[rk];
                let is_rec_label = tk.t == K.id && rk + 1 < rend && (is_punct(body, rk + 1, ":") || (is_op(body, rk + 1, "?") && rk + 2 < rend && is_punct(body, rk + 2, ":")));
                if (tk.t == K.id && !is_rec_label) {
                    let bpi = gen_param_index(d.params, tk.v);
                    if (bpi >= 0) {
                        if (bound[bpi].k == K.tnone) { all_sub_ok = false; break; };
                        let bstr = types.tstr(gen_resolve_args(st, bound[bpi], 0));
                        let bsafe = bstr.replace("$", "__YCC_DOLLAR__");
                        let bts = lexer.tokenize(bsafe);
                        for bti in 0..len(bts) - 1 {
                            let bt = bts[bti];
                            if (bt.v.contains("__YCC_DOLLAR__")) { bt = { ...bt, v: bt.v.replace("__YCC_DOLLAR__", "$") }; };
                            rtoks += bt;
                        };
                        continue;
                    };
                };
                rtoks += tk;
            };
            if (all_sub_ok && len(rtoks) > 0) {
                rtoks += { ...body[0], t: K.eof, v: "" };
                let expanded: [Tok] = [];
                gen_expand(st, rtoks, 0, len(rtoks) - 1, "", depth + 1, false, expanded);
                expanded += { ...body[0], t: K.eof, v: "" };
                let ep = parse_type_full(expanded, 0);
                if (type_err(ep.node).k != K.err) { sub = { ok: true, typ: ep.node }; };
            };
        } else {
            sub = gen_subst_params(st, ret_p.node, d.params, bound);
        };
        if (sub.ok) {
            let cost = np - na;
            for pi in 0..np {
                let ai = slots[pi];
                if (ai < 0) { continue; };
                let wsub = gen_subst_params(st, info.ptypes[pi], d.params, bound);
                if (wsub.ok) {
                    let uw = gen_unfold_type(st, ts, wsub.typ);
                    let ua = gen_unfold_type(st, ts, arg_ts[ai]);
                    if (uw.k == K.treadonly) { uw = (uw as TOf).of; };
                    if (ua.k == K.treadonly) { ua = (ua as TOf).of; };
                    if (!types.teq(ua, uw)) { cost += 65536; };
                };
            };
            if (cost < best_cost) {
                best_cost = cost;
                best_results = [sub.typ];
            } else if (cost == best_cost) {
                best_results += sub.typ;
            };
        };
    };
    if (len(best_results) == 1) { return best_results[0]; };
    if (len(best_results) > 1) {
        let u0 = gen_unfold_type(st, ts, best_results[0]);
        let same = true;
        for ri in 1..len(best_results) {
            if (!types.teq(gen_unfold_type(st, ts, best_results[ri]), u0)) { same = false; break; };
        };
        if (same) { return best_results[0]; };
    };
    { k: K.tnone }
};

def gen_def_ret(st: GenState, ts: [Tok], before: long, c: Call, name: str, depth: long) -> { found: bool, typ: Type } {
    if (len(st.jobs) > 0) {
        for job in st.jobs {
            if (job.name == name && job.decl.head.v == "def") {
                let jbody = job.decl.body;
                let open = 0;
                while (open < len(jbody) && !is_punct(jbody, open, "(")) { open++; };
                if (open < len(jbody)) {
                    let saved_b = gen_bindings;
                    gen_bindings = job.args;
                    let info = gen_def_info(jbody, open - 1);
                    let j = info.after;
                    let rtyp: Type = { k: K.tnone };
                    if (j + 1 < len(jbody) && is_op(jbody, j, "->")) {
                        // Substitute job.args tokens in return type slice so nested generic types like Box<T> expand cleanly
                        let rstart = j + 1;
                        let rend = rstart;
                        let rd = 0;
                        while (rend < len(jbody)) {
                            if (rd == 0 && (is_punct(jbody, rend, "{") || is_punct(jbody, rend, ";") || is_op(jbody, rend, "=>"))) {
                                // Only break on `{` if it's not starting a record return type
                                if (!is_punct(jbody, rend, "{") || rend > rstart) { break; };
                            };
                            if (is_punct(jbody, rend, "(") || is_punct(jbody, rend, "[") || is_punct(jbody, rend, "{")) { rd++; }
                            else if (is_punct(jbody, rend, ")") || is_punct(jbody, rend, "]") || is_punct(jbody, rend, "}")) { if (rd > 0) { rd--; }; };
                            rend++;
                        };
                        let rtoks: [Tok] = [];
                        for rk in rstart..rend {
                            let tk = jbody[rk];
                            let is_rec_label = tk.t == K.id && rk + 1 < rend && (is_punct(jbody, rk + 1, ":") || (is_op(jbody, rk + 1, "?") && rk + 2 < rend && is_punct(jbody, rk + 2, ":")));
                            if (tk.t == K.id && !is_rec_label) {
                                for jb in job.args {
                                    if (jb.param == tk.v) { tk = { ...tk, v: jb.arg }; break; };
                                };
                            };
                            rtoks += tk;
                        };
                        rtoks += { ...jbody[0], t: K.eof, v: "" };
                        let expanded: [Tok] = [];
                        gen_expand(st, rtoks, 0, len(rtoks) - 1, "", depth + 1, false, expanded);
                        expanded += { ...jbody[0], t: K.eof, v: "" };
                        let rp = parse_type_full(expanded, 0);
                        if (type_err(rp.node).k != K.err) { rtyp = rp.node; };
                    };
                    gen_bindings = saved_b;
                    if (rtyp.k != K.tnone) { return { found: true, typ: rtyp }; };
                };
            };
        };
    };
    if (gen_is_bound(st, ts, before, name, c.line)) {
        let ft = gen_unfold_type(st, ts, gen_actual(st, ts, before, c.callee, depth + 1));
        if (ft.k == K.tfunc) { return { found: true, typ: (ft as TFunc).ret }; };
        return { found: true, typ: { k: K.tnone } };
    };
    // Pass 1: enclosing local scopes visible at `before` (innermost scope shadows outer/top-level)
    let local_cands: [long] = [];
    let scope_found = false;
    let braces = 0;
    let bi = before - 1;
    while (bi > 0) {
        if (is_punct(ts, bi, "}")) { braces++; }
        else if (is_punct(ts, bi, "{")) {
            if (braces > 0) { braces--; }
            else if (len(local_cands) > 0) { scope_found = true; break; };
        } else if (braces == 0 && ts[bi].v == name && ts[bi - 1].v == "def" && is_punct(ts, bi + 1, "(") && import_file(ts[bi].line) == import_file(c.line)) {
            local_cands += bi;
        };
        bi--;
    };
    let cands: [long] = [];
    if (scope_found) {
        cands = local_cands;
    } else {
        // Pass 2: top-level `def`s in the same file (brace depth 0)
        let td = 0;
        for fi in 1..len(ts) - 1 {
            if (is_punct(ts, fi, "{")) { td++; }
            else if (is_punct(ts, fi, "}") && td > 0) { td--; }
            else if (td == 0 && ts[fi].v == name && ts[fi - 1].v == "def" && is_punct(ts, fi + 1, "(") && import_file(ts[fi].line) == import_file(c.line)) {
                cands += fi;
            };
        };
    };
    let arg_ts: [Type] = [];
    for a in c.args { arg_ts += gen_actual(st, ts, before, a, depth + 1); };
    if (len(cands) == 0) {
        let gr = gen_generic_def_ret(st, ts, before, c, name, arg_ts, depth);
        if (gr.k != K.tnone) { return { found: true, typ: gr }; };
        return { found: false, typ: { k: K.tnone } };
    };
    let matched: [long] = [];
    let exact: [long] = [];
    let exact_arity: [long] = [];
    for ci in cands {
        let info = gen_def_info(ts, ci);
        let np = len(info.pnames);
        let na = len(c.args);
        if (na > np) { continue; };
        let slots: [long] = [];
        for _ in 0..np { slots += -1; };
        let map_ok = true;
        for k in 0..na {
            let slot = k;
            if (len(c.names) > k && c.names[k] != "") {
                let lbl = c.names[k];
                slot = -1;
                for pi in 0..np { if (info.pnames[pi] == lbl) { slot = pi; break; }; };
                if (slot < 0) { map_ok = false; break; };
            };
            if (slot >= np || slots[slot] >= 0) { map_ok = false; break; };
            slots[slot] = k;
        };
        if (!map_ok) { continue; };
        for pi in 0..np {
            if (slots[pi] < 0 && !info.opt[pi]) { map_ok = false; break; };
        };
        if (!map_ok) { continue; };
        let ok_compat = true;
        let ok_exact = true;
        for pi in 0..np {
            let ai = slots[pi];
            if (ai < 0) { continue; };
            let pt = gen_unfold_type(st, ts, info.ptypes[pi]);
            let at = gen_unfold_type(st, ts, arg_ts[ai]);
            if (at.k != K.tnone && pt.k != K.tnone) {
                if (!types.teq(at, pt)) { ok_exact = false; };
                if (!types.accepts(at, pt) && !(at.k == K.tlong && gen_is_int_lit(c.args[ai]) && types.is_num_kind(pt))) { ok_compat = false; };
            };
        };
        if (ok_compat) { matched += ci; };
        if (ok_exact) {
            exact += ci;
            if (na == np) { exact_arity += ci; };
        };
    };
    let pick = -1;
    if (len(exact_arity) == 1) { pick = exact_arity[0]; }
    else if (len(exact) == 1) { pick = exact[0]; }
    else if (len(matched) == 1) {
        let gr = gen_generic_def_ret(st, ts, before, c, name, arg_ts, depth);
        if (gr.k != K.tnone) { return { found: true, typ: gr }; };
        pick = matched[0];
    };
    if (pick < 0) {
        // Fallback to generic overload if a generic `def name<...>` exists
        let gr = gen_generic_def_ret(st, ts, before, c, name, arg_ts, depth);
        if (gr.k != K.tnone) { return { found: true, typ: gr }; };
        return { found: true, typ: { k: K.tnone } };
    };
    let info = gen_def_info(ts, pick);
    let j = info.after;
    if (j + 1 < len(ts) && is_op(ts, j, "->")) {
        return { found: true, typ: parse_type_full(ts, j + 1).node };
    };
    // Inferred-return `def` without `->`: infer body with parameter types seeded.
    let bp = j;
    if (is_op(ts, bp, "=>")) { bp++; };
    if (bp < len(ts) && (is_punct(ts, bp, "{") || is_op(ts, j, "=>"))) {
        let fn_locals: [Field] = [];
        for k in 0..len(info.pnames) {
            fn_locals += { name: info.pnames[k], opt: false, typ: info.ptypes[k] };
        };
        for loc in st.locals { fn_locals += loc; };
        let body = parse_expr(ts, bp).node;
        let rt = gen_actual({ ...st, locals: fn_locals }, ts, pick - 1, body, depth + 1);
        return { found: true, typ: rt };
    };
    { found: true, typ: { k: K.tnone } }
};

def gen_lambda_param_index(ts: [Tok], lo: long, hi: long, name: str) -> long {
    if (hi == lo + 1 && ts[lo].t == K.id && ts[lo].v == name) { return 0; };
    if (is_punct(ts, lo, "(") && is_punct(ts, hi - 1, ")")) {
        let idx = 0;
        let p = lo + 1;
        let d = 0;
        while (p < hi - 1) {
            let slo = p;
            while (p < hi - 1) {
                if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
                else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) { d--; }
                else if (d == 0 && is_punct(ts, p, ",")) { break; };
                p++;
            };
            if (slo < p && ts[slo].t == K.id && ts[slo].v == name) { return idx; };
            idx++;
            if (p < hi - 1 && is_punct(ts, p, ",")) { p++; };
        };
    };
    -1
};

def gen_lambda_param_type(st: GenState, ts: [Tok], k: long, arrow_pos: long, name: str, depth: long) -> Type {
    let lpi = gen_lambda_param_index(ts, k + 1, arrow_pos, name);
    if (lpi < 0 || k < 0) { return { k: K.tnone }; };
    // Case A: `let cb: (P0, ...) -> R = <lambda>`
    if (is_op(ts, k, "=")) {
        let j = k - 1;
        let d = 0;
        while (j >= 0) {
            if (is_punct(ts, j, ")") || is_punct(ts, j, "]") || is_punct(ts, j, "}")) { d++; }
            else if (is_punct(ts, j, "(") || is_punct(ts, j, "[") || is_punct(ts, j, "{")) {
                if (d == 0) { break; };
                d--;
            } else if (d == 0 && is_punct(ts, j, ":")) {
                let ft = gen_unfold_type(st, ts, parse_type_full(ts, j + 1).node);
                if (ft.k == K.tfunc && lpi < len((ft as TFunc).args)) { return (ft as TFunc).args[lpi]; };
                break;
            } else if (d == 0 && (is_punct(ts, j, ";") || ts[j].v == "let" || ts[j].v == "const")) {
                break;
            };
            j--;
        };
        return { k: K.tnone };
    };
    // Case C: record-literal field lambda `{ ..., field: <lambda>, ... }`
    if (is_punct(ts, k, ":") && k >= 2 && ts[k - 1].t == K.id) {
        let field_name = ts[k - 1].v;
        let rp = k - 2;
        let rd = 0;
        let brace_pos = -1;
        while (rp >= 0) {
            if (is_punct(ts, rp, ")") || is_punct(ts, rp, "]") || is_punct(ts, rp, "}")) { rd++; }
            else if (is_punct(ts, rp, "(") || is_punct(ts, rp, "[") || is_punct(ts, rp, "{")) {
                if (rd == 0) {
                    if (is_punct(ts, rp, "{")) { brace_pos = rp; };
                    break;
                };
                rd--;
            };
            rp--;
        };
        if (brace_pos > 0) {
            let expected_rec: Type = { k: K.tnone };
            let bp = brace_pos - 1;
            if (is_op(ts, bp, "=")) {
                let j = bp - 1;
                let jd = 0;
                while (j >= 0) {
                    if (is_punct(ts, j, ")") || is_punct(ts, j, "]") || is_punct(ts, j, "}")) { jd++; }
                    else if (is_punct(ts, j, "(") || is_punct(ts, j, "[") || is_punct(ts, j, "{")) {
                        if (jd == 0) { break; };
                        jd--;
                    } else if (jd == 0 && is_punct(ts, j, ":")) {
                        expected_rec = parse_type_full(ts, j + 1).node;
                        break;
                    } else if (jd == 0 && (is_punct(ts, j, ";") || ts[j].v == "let" || ts[j].v == "const")) {
                        break;
                    };
                    j--;
                };
            } else {
                let clabel = "";
                let cscan = bp;
                if (is_punct(ts, bp, ":") && bp >= 2 && ts[bp - 1].t == K.id && (is_punct(ts, bp - 2, "(") || is_punct(ts, bp - 2, ","))) {
                    clabel = ts[bp - 1].v;
                    cscan = bp - 2;
                };
                if (is_punct(ts, cscan, "(") || is_punct(ts, cscan, ",")) {
                    let cp = cscan;
                    let cd = 0;
                    let carg_idx = 0;
                    let copen = -1;
                    while (cp >= 0) {
                        if (is_punct(ts, cp, ")") || is_punct(ts, cp, "]") || is_punct(ts, cp, "}")) { cd++; }
                        else if (is_punct(ts, cp, "(") || is_punct(ts, cp, "[") || is_punct(ts, cp, "{")) {
                            if (cd == 0) {
                                if (is_punct(ts, cp, "(")) { copen = cp; };
                                break;
                            };
                            cd--;
                        } else if (cd == 0 && is_punct(ts, cp, ",")) {
                            carg_idx++;
                        };
                        cp--;
                    };
                    if (copen > 0 && ts[copen - 1].t == K.id) {
                        let cfname = ts[copen - 1].v;
                        for ti in 1..len(ts) {
                            if (ts[ti].t == K.id && ts[ti].v == cfname && ts[ti - 1].v == "def" && ti + 1 < len(ts) && is_punct(ts, ti + 1, "(")) {
                                let cinfo = gen_def_info(ts, ti);
                                let cpi = carg_idx;
                                if (clabel != "") {
                                    cpi = -1;
                                    for pk in 0..len(cinfo.pnames) { if (cinfo.pnames[pk] == clabel) { cpi = pk; break; }; };
                                };
                                if (cpi >= 0 && cpi < len(cinfo.ptypes)) {
                                    expected_rec = cinfo.ptypes[cpi];
                                    break;
                                };
                            };
                        };
                    };
                };
            };
            if (expected_rec.k != K.tnone) {
                let urec = gen_unwrap_ro(st, ts, expected_rec);
                if (urec.k == K.trec) {
                    let ft = gen_unfold_type(st, ts, types.member_field_type(urec, field_name));
                    if (ft.k == K.tfunc && lpi < len((ft as TFunc).args)) { return (ft as TFunc).args[lpi]; };
                };
            };
        };
    };
    // Case B: `callee(arg0, ..., <lambda>, ...)` or named arg `callee(..., label: <lambda>, ...)`
    let arg_label = "";
    let scan_k = k;
    if (is_punct(ts, k, ":") && k >= 2 && ts[k - 1].t == K.id && (is_punct(ts, k - 2, "(") || is_punct(ts, k - 2, ","))) {
        arg_label = ts[k - 1].v;
        scan_k = k - 2;
    };
    if (is_punct(ts, scan_k, "(") || is_punct(ts, scan_k, ",")) {
        let p = scan_k;
        let d = 0;
        let arg_idx = 0;
        let open_pos = -1;
        while (p >= 0) {
            if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) { d++; }
            else if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) {
                if (d == 0) {
                    if (is_punct(ts, p, "(")) { open_pos = p; };
                    break;
                };
                d--;
            } else if (d == 0 && is_punct(ts, p, ",")) {
                arg_idx++;
            };
            p--;
        };
        if (open_pos <= 0) { return { k: K.tnone }; };
        let cpos = open_pos - 1;
        // Subcase B1: `<recv>.<method>(<lambda>, ...)` (array methods + record-field callbacks)
        if (cpos >= 2 && (ts[cpos].t == K.id || ts[cpos].v == "foreach") && is_op(ts, cpos - 1, ".")) {
            let mname = ts[cpos].v;
            let rt = gen_unwrap_ro(st, ts, gen_receiver(st, ts, cpos - 1));
            if (arg_idx == 0 && mname in ["map", "filter", "foreach", "all", "some", "every", "find", "sort", "sorted", "reduce", "fill"]) {
                if (rt.k == K.tarr || rt.k == K.tarrfix || rt.k == K.tview) {
                    let elem = types.arr_elem_of(rt);
                    if (mname == "fill") { if (lpi == 0) { return { k: K.tlong }; }; return { k: K.tnone }; };
                    if (mname == "sort" || mname == "sorted") { return elem; };
                    if (mname == "reduce") {
                        if (lpi == 1) { return elem; };
                        if (lpi == 0) {
                            let pa = parse_args(ts, open_pos + 1);
                            if (len(pa.args) >= 2) { return gen_actual(st, ts, open_pos, pa.args[1], depth + 1); };
                        };
                        return { k: K.tnone };
                    };
                    if (lpi == 0) { return elem; };
                    if (lpi == 1) { return { k: K.tlong }; };
                };
            };
            if (rt.k == K.trec) {
                let ft = gen_unfold_type(st, ts, types.member_field_type(rt, mname));
                if (ft.k == K.tfunc && arg_idx < len((ft as TFunc).args)) {
                    let pt = gen_unfold_type(st, ts, (ft as TFunc).args[arg_idx]);
                    if (pt.k == K.tfunc && lpi < len((pt as TFunc).args)) { return (pt as TFunc).args[lpi]; };
                };
            };
            return { k: K.tnone };
        };
        // Subcase B2: `fname(...)` or `fname<...>(...)`
        let fname = "";
        let name_pos = cpos;
        let has_targs = false;
        let targs_open = -1;
        if (is_op(ts, cpos, ">")) {
            let td = 1;
            let tp = cpos - 1;
            while (tp > 0 && td > 0) {
                if (is_op(ts, tp, ">")) { td++; }
                else if (is_op(ts, tp, "<")) { td--; };
                if (td == 0) { break; };
                tp--;
            };
            if (td == 0 && tp > 0 && ts[tp - 1].t == K.id) {
                fname = ts[tp - 1].v;
                name_pos = tp - 1;
                has_targs = true;
                targs_open = tp;
            };
        } else if (ts[cpos].t == K.id) {
            fname = ts[cpos].v;
        };
        if (fname != "") {
            // Check lexical shadowing (local let/const/param) FIRST so shadowed top-level defs never win
            if (!has_targs && gen_is_bound(st, ts, name_pos, fname, ts[name_pos].line)) {
                let id_leaf: Node = { eid: 0, k: K.id, v: fname, line: ts[name_pos].line, col: ts[name_pos].col };
                let ft = gen_unfold_type(st, ts, gen_actual(st, ts, name_pos, id_leaf, depth + 1));
                if (ft.k == K.tfunc && arg_idx < len((ft as TFunc).args)) {
                    let pt = gen_unfold_type(st, ts, (ft as TFunc).args[arg_idx]);
                    if (pt.k == K.tfunc && lpi < len((pt as TFunc).args)) { return (pt as TFunc).args[lpi]; };
                };
                return { k: K.tnone };
            };
            // Non-generic top-level `def fname(...)`
            if (!has_targs) {
                let found_t: Type = { k: K.tnone };
                let multi = false;
                for ti in 1..len(ts) {
                    if (ts[ti].t == K.id && ts[ti].v == fname && ts[ti - 1].v == "def" && ti + 1 < len(ts) && is_punct(ts, ti + 1, "(")) {
                        let info = gen_def_info(ts, ti);
                        let pi = arg_idx;
                        if (arg_label != "") {
                            pi = -1;
                            for pk in 0..len(info.pnames) { if (info.pnames[pk] == arg_label) { pi = pk; break; }; };
                        };
                        if (pi >= 0 && pi < len(info.ptypes)) {
                            let pt = gen_unfold_type(st, ts, info.ptypes[pi]);
                            if (pt.k == K.tfunc && lpi < len((pt as TFunc).args)) {
                                let cand = (pt as TFunc).args[lpi];
                                if (found_t.k == K.tnone) { found_t = cand; }
                                else if (!types.teq(gen_unfold_type(st, ts, found_t), gen_unfold_type(st, ts, cand))) { multi = true; };
                            };
                        };
                    };
                };
                if (!multi && found_t.k != K.tnone) { return found_t; };
            };
            // Generic higher-order `def fname<...>(...)`
            let gfound: Type = { k: K.tnone };
            let gmulti = false;
            let pa = parse_args(ts, open_pos + 1);
            let exp_types: [Type] = [];
            if (has_targs) {
                let ga = gen_args(st, ts, targs_open, cpos + 1);
                for arg_ts in ga.args {
                    let tcopy: [Tok] = arg_ts[:];
                    tcopy += { ...ts[cpos], t: K.eof, v: "" };
                    exp_types += parse_type_full(tcopy, 0).node;
                };
            };
            for di in 0..len(st.decls) {
                let d = st.decls[di];
                if (d.name != fname || d.head.v != "def" || d.kind == "ctor" || d.kind == "method") { continue; };
                let body = d.body;
                let bop = 0;
                while (bop < len(body) && !is_punct(body, bop, "(")) { bop++; };
                if (bop >= len(body)) { continue; };
                let saved = gen_bindings;
                gen_bindings = [];
                let info = gen_def_info(body, bop - 1);
                gen_bindings = saved;
                let np = len(info.pnames);
                let target_pi = arg_idx;
                if (arg_label != "") {
                    target_pi = -1;
                    for pk in 0..np { if (info.pnames[pk] == arg_label) { target_pi = pk; break; }; };
                };
                if (target_pi < 0 || target_pi >= np) { continue; };
                let bound: [Type] = [];
                for _ in 0..len(d.params) { bound += { k: K.tnone }; };
                if (has_targs) {
                    if (len(exp_types) != len(d.params)) { continue; };
                    for bi in 0..len(d.params) { bound[bi] = exp_types[bi]; };
                } else {
                    for ai in 0..len(pa.args) {
                        if (pa.args[ai].k == K.func) { continue; };
                        let slot = ai;
                        if (ai < len(pa.names) && pa.names[ai] != "") {
                            slot = -1;
                            for pk in 0..np { if (info.pnames[pk] == pa.names[ai]) { slot = pk; break; }; };
                        };
                        if (slot < 0 || slot >= np) { continue; };
                        let at = gen_actual(st, ts, name_pos, pa.args[ai], depth + 1);
                        if (at.k != K.tnone) { gen_bind_param(st, ts, info.ptypes[slot], at, d.params, bound, pa.args[ai]); };
                    };
                };
                let fpt = gen_unfold_type(st, ts, info.ptypes[target_pi]);
                if (fpt.k == K.tfunc && lpi < len((fpt as TFunc).args)) {
                    let sub = gen_subst_params(st, (fpt as TFunc).args[lpi], d.params, bound);
                    if (sub.ok) {
                        let cand = sub.typ;
                        if (gfound.k == K.tnone) { gfound = cand; }
                        else if (!types.teq(gen_unfold_type(st, ts, gfound), gen_unfold_type(st, ts, cand))) { gmulti = true; };
                    };
                } else {
                    let sub = gen_subst_params(st, info.ptypes[target_pi], d.params, bound);
                    if (sub.ok) {
                        let pt = gen_unfold_type(st, ts, sub.typ);
                        if (pt.k == K.tfunc && lpi < len((pt as TFunc).args)) {
                            let cand = (pt as TFunc).args[lpi];
                            if (gfound.k == K.tnone) { gfound = cand; }
                            else if (!types.teq(gen_unfold_type(st, ts, gfound), gen_unfold_type(st, ts, cand))) { gmulti = true; };
                        };
                    };
                };
            };
            if (!gmulti && gfound.k != K.tnone) { return gfound; };
        };
    };
    { k: K.tnone }
};

def gen_enum_variant_types(ts: [Tok], ename: str, vname: str) -> [Type] {
    for i in 1..len(ts) - 2 {
        if (ts[i - 1].v == "enum" && ts[i].t == K.id && ts[i].v == ename && is_punct(ts, i + 1, "{")) {
            let close = gen_close(ts, i + 2, len(ts));
            let p = i + 2;
            while (p < close) {
                if (ts[p].t == K.id && ts[p].v == vname && p + 1 < close && is_punct(ts, p + 1, "(")) {
                    let out: [Type] = [];
                    let q = p + 2;
                    while (q < close && !is_punct(ts, q, ")")) {
                        let pt = parse_type_full(ts, q);
                        if (type_err(pt.node).k == K.err) { break; };
                        out += pt.node;
                        q = pt.pos;
                        if (q < close && is_punct(ts, q, ",")) { q++; };
                    };
                    return out;
                };
                p++;
            };
        };
    };
    []
};

def gen_enum_variant_rec(ts: [Tok], ename: str, vname: str) -> Type {
    for i in 1..len(ts) - 2 {
        if (ts[i - 1].v == "enum" && ts[i].t == K.id && ts[i].v == ename && is_punct(ts, i + 1, "{")) {
            let close = gen_close(ts, i + 2, len(ts));
            let p = i + 2;
            while (p < close) {
                if (ts[p].t == K.id && ts[p].v == vname && p + 1 < close && is_punct(ts, p + 1, "{")) {
                    let pt = parse_type_full(ts, p + 1);
                    if (pt.node.k == K.trec) { return pt.node; };
                    return { k: K.tnone };
                };
                p++;
            };
        };
    };
    { k: K.tnone }
};

def gen_extract_pat_type(st: GenState, ts: [Tok], lo: long, hi: long, name: str, subj: Type) -> Type {
    hi = gen_pat_end(ts, lo, hi);
    if (lo >= hi) { return { k: K.tnone }; };
    // Typed union pattern `<Type> <name>` (e.g. `long x`, `[long] xs`, `Box b`)
    if (hi >= lo + 2 && ts[hi - 1].t == K.id && ts[hi - 1].v == name && ts[lo].v != "some") {
        let pt = parse_type_full(ts, lo);
        if (pt.pos == hi - 1 && type_err(pt.node).k != K.err) { return pt.node; };
    };
    // Tagged-enum payload pattern `Enum.Variant(p0, ...)`
    if (lo + 5 <= hi && ts[lo].t == K.id && is_op(ts, lo + 1, ".") && ts[lo + 2].t == K.id && is_punct(ts, lo + 3, "(") && is_punct(ts, hi - 1, ")")) {
        let vtypes = gen_enum_variant_types(ts, ts[lo].v, ts[lo + 2].v);
        if (len(vtypes) > 0) {
            let p = lo + 4;
            let idx = 0;
            while (p < hi - 1 && idx < len(vtypes)) {
                let slo = p;
                let d = 0;
                while (p < hi - 1) {
                    if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
                    else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) { d--; }
                    else if (d == 0 && is_punct(ts, p, ",")) { break; };
                    p++;
                };
                if (gen_pat_binds(ts, slo, p, name)) { return self(st, ts, slo, p, name, vtypes[idx]); };
                idx++;
                if (p < hi - 1 && is_punct(ts, p, ",")) { p++; };
            };
        };
        return { k: K.tnone };
    };
    if (subj.k == K.tnone) { return { k: K.tnone }; };
    let u = gen_unwrap_ro(st, ts, subj);
    // Bare identifier pattern `name`
    if (hi == lo + 1 && ts[lo].t == K.id && ts[lo].v == name) { return subj; };
    // `some(<inner>)`
    if (lo + 3 <= hi && ts[lo].v == "some" && is_punct(ts, lo + 1, "(") && is_punct(ts, hi - 1, ")")) {
        if (u.k == K.topt) { return self(st, ts, lo + 2, hi - 1, name, (u as TOf).of); };
        return { k: K.tnone };
    };
    // Array destructuring pattern `[p0, p1, ...rest]`
    if (is_punct(ts, lo, "[") && is_punct(ts, hi - 1, "]") && (u.k == K.tarr || u.k == K.tarrfix)) {
        let elem = types.arr_elem_of(u);
        let p = lo + 1;
        while (p < hi - 1) {
            let slo = p;
            let d = 0;
            while (p < hi - 1) {
                if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
                else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) { d--; }
                else if (d == 0 && is_punct(ts, p, ",")) { break; };
                p++;
            };
            let shi = p;
            if (slo < shi && is_op(ts, slo, "...")) {
                if (gen_pat_binds(ts, slo + 1, shi, name)) { return self(st, ts, slo + 1, shi, name, { k: K.tarr, of: elem }); };
            } else if (gen_pat_binds(ts, slo, shi, name)) {
                return self(st, ts, slo, shi, name, elem);
            };
            if (p < hi - 1 && is_punct(ts, p, ",")) { p++; };
        };
        return { k: K.tnone };
    };
    // Tuple pattern `(p0, p1, ...)`
    if (is_punct(ts, lo, "(") && is_punct(ts, hi - 1, ")") && u.k == K.trec) {
        let p = lo + 1;
        let idx = 0;
        while (p < hi - 1) {
            let slo = p;
            let d = 0;
            while (p < hi - 1) {
                if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
                else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) { d--; }
                else if (d == 0 && is_punct(ts, p, ",")) { break; };
                p++;
            };
            let shi = p;
            if (gen_pat_binds(ts, slo, shi, name)) {
                let ft = types.member_field_type(u, "$" + idx as str);
                return self(st, ts, slo, shi, name, ft);
            };
            idx++;
            if (p < hi - 1 && is_punct(ts, p, ",")) { p++; };
        };
        return { k: K.tnone };
    };
    // Record pattern `{ f0, f1: p1, ... }`
    if (is_punct(ts, lo, "{") && is_punct(ts, hi - 1, "}") && u.k == K.trec) {
        let p = lo + 1;
        while (p < hi - 1) {
            let slo = p;
            let d = 0;
            while (p < hi - 1) {
                if (is_punct(ts, p, "(") || is_punct(ts, p, "[") || is_punct(ts, p, "{")) { d++; }
                else if (is_punct(ts, p, ")") || is_punct(ts, p, "]") || is_punct(ts, p, "}")) { d--; }
                else if (d == 0 && is_punct(ts, p, ",")) { break; };
                p++;
            };
            let shi = p;
            if (slo < shi && ts[slo].t == K.id) {
                let fname = ts[slo].v;
                let sub_lo = slo;
                if (slo + 1 < shi && is_punct(ts, slo + 1, ":")) { sub_lo = slo + 2; };
                if (gen_pat_binds(ts, sub_lo, shi, name)) {
                    let ft = types.member_field_type(u, fname);
                    return self(st, ts, sub_lo, shi, name, ft);
                };
            };
            if (p < hi - 1 && is_punct(ts, p, ",")) { p++; };
        };
        return { k: K.tnone };
    };
    { k: K.tnone }
};

def gen_actual(st: GenState, ts: [Tok], before: long, arg: Node, depth: long) -> Type {
    if (depth > 32) { return { k: K.tnone }; };
    if (arg.k == K.cast) { return (arg as Narrow).typ; };
    if (arg.k == K.narrow) {
        let nr = arg as Narrow;
        if (nr.typ.k == K.tpat) { return self(st, ts, before, nr.e, depth + 1); };
        return nr.typ;
    };
    if (arg.k == K.bin) {
        let bin = arg as Bin;
        let l = self(st, ts, before, bin.l, depth + 1);
        let r = self(st, ts, before, bin.r, depth + 1);
        if l.k in [K.tname, K.trec, K.tunion] || r.k in [K.tname, K.trec, K.tunion] {
            let made = gen_operator(ts, bin.op, l, r);
            if made.k != K.tnone || !(bin.op in ["==", "!=", "<", ">", "<=", ">=", "in", "&&", "||"]) { return made }
        }
        if (l.k != K.tnone && r.k != K.tnone) { return types.binary_result(bin, l, r); };
    } else if (arg.k == K.rec) {
        let rec = arg as RecLit;
        let fields: [Field] = [];
        for i in 0..len(rec.keys) {
            let ft = self(st, ts, before, rec.vals[i], depth + 1);
            if (ft.k == K.tnone) { return { k: K.tnone }; };
            if (rec.keys[i] == "...") {
                let was_ro = gen_unfold_type(st, ts, ft).k == K.treadonly;
                let st_t = gen_unwrap_ro(st, ts, ft);
                if (st_t.k != K.trec) { return { k: K.tnone }; };
                for sf0 in (st_t as TRec).fields {
                    let sft: Type = sf0.typ;
                    if (was_ro) {
                        let usf = gen_unfold_type(st, ts, sft);
                        if (usf.k != K.treadonly && (usf.k in [K.trec, K.tmap, K.tset, K.tarr, K.tarrfix, K.tview, K.tunion, K.topt, K.tpack, K.tptr, K.tmmio])) {
                            sft = { k: K.treadonly, of: sft };
                        };
                    };
                    let sf: Field = { name: sf0.name, opt: sf0.opt, typ: sft };
                    let replaced = false;
                    for fi in 0..len(fields) {
                        if (fields[fi].name == sf.name) { fields[fi] = sf; replaced = true; break; };
                    };
                    if (!replaced) { fields += sf; };
                };
            } else {
                let nf: Field = { name: rec.keys[i], opt: false, typ: ft };
                let replaced = false;
                for fi in 0..len(fields) {
                    if (fields[fi].name == nf.name) { fields[fi] = nf; replaced = true; break; };
                };
                if (!replaced) { fields += nf; };
            };
        };
        return { k: K.trec, fields: fields };
    } else if (arg.k == K.map) {
        let mp = arg as RecLit;
        if (len(mp.vals) > 0) {
            let vt = self(st, ts, before, mp.vals[0], depth + 1);
            if (vt.k != K.tnone) { return { k: K.tmap, key: { k: K.tstr }, of: vt }; };
        };
    } else if (arg.k == K.setlit) {
        let sl = arg as ArrLit;
        if (len(sl.elems) > 0) {
            let et = self(st, ts, before, sl.elems[0], depth + 1);
            if (et.k != K.tnone) { return { k: K.tset, of: et }; };
        };
    } else if (arg.k == K.func) {
        let f = arg as Func;
        let all_typed = true;
        for pt in f.ptypes { if (pt.k == K.tnone) { all_typed = false; break; }; };
        if (all_typed) {
            let fn_locals: [Field] = [];
            for k in 0..len(f.params) {
                fn_locals += { name: f.params[k], opt: false, typ: f.ptypes[k] };
            };
            for loc in st.locals { fn_locals += loc; };
            let rt = if (f.ret.k != K.tnone) { f.ret } else { self({ ...st, locals: fn_locals }, ts, before, f.body, depth + 1) };
            if (rt.k != K.tnone) { return { k: K.tfunc, args: f.ptypes, ret: rt, eff: f.eff }; };
        };
    } else if (arg.k == K.fstr) {
        return { k: K.tstr };
    } else if (arg.k == K.kw_if) {
        let ie = arg as If;
        let tt = self(st, ts, before, ie.then, depth + 1);
        if (tt.k != K.tnone) { return tt; };
        if (ie.has_else) { return self(st, ts, before, ie.els, depth + 1); };
    } else if (arg.k == K.block) {
        let stmts = (arg as Block).stmts;
        if (len(stmts) > 0) {
            let blk_locals: [Field] = st.locals[:];
            for si in 0..len(stmts) - 1 {
                let s0 = stmts[si];
                if (s0.k == K.decl) {
                    let dl = s0 as Decl;
                    let dt: Type = if (dl.typ.k != K.tnone) { dl.typ } else { self({ ...st, locals: blk_locals }, ts, before, dl.v, depth + 1) };
                    let next_locals: [Field] = [{ name: dl.name, opt: false, typ: dt }];
                    for loc in blk_locals { next_locals += loc; };
                    blk_locals = next_locals;
                };
            };
            return self({ ...st, locals: blk_locals }, ts, before, stmts[len(stmts) - 1], depth + 1);
        };
    } else if arg.k == K.trycatch && !(arg as TryCatch).block {
        let body = self(st, ts, before, (arg as TryCatch).body, depth + 1);
        return types.try_parts(gen_unfold_type(st, ts, body)).ok
    } else if (arg.k == K.un) {
        let u = arg as Un;
        if (u.op == "!") { return { k: K.tbool }; };
        let inner = self(st, ts, before, u.e, depth + 1);
        if (u.op == "-" || u.op == "~") { return inner; };
        if u.op == "try" { return types.try_parts(gen_unfold_type(st, ts, inner)).ok }
    } else if (arg.k == K.index) {
        let raw_base = self(st, ts, before, (arg as Index).arr, depth + 1);
        let was_ro = gen_unfold_type(st, ts, raw_base).k == K.treadonly;
        let base = gen_unwrap_ro(st, ts, raw_base);
        let elem: Type = { k: K.tnone };
        if (base.k == K.tarr || base.k == K.tarrfix || base.k == K.tview) { elem = types.arr_elem_of(base); }
        else if (base.k == K.tstr) { return { k: K.tbyte }; }
        else if (base.k == K.tmap) { elem = { k: K.topt, of: (base as TMap).of }; };
        if (elem.k != K.tnone) {
            if (was_ro) {
                let ue = gen_unfold_type(st, ts, elem);
                if (ue.k != K.treadonly && (ue.k in [K.trec, K.tmap, K.tset, K.tarr, K.tarrfix, K.tview, K.tunion, K.topt, K.tpack, K.tptr, K.tmmio])) {
                    return { k: K.treadonly, of: elem };
                };
            };
            return elem;
        };
    } else if (arg.k == K.dot) {
        let dot = arg as Dot;
        let base = gen_unwrap_ro(st, ts, self(st, ts, before, dot.obj, depth + 1));
        if (base.k == K.tname) {
            let bn = (base as TName).name;
            let dp = -1;
            for bi in 0..len(bn) { if (bn[bi] == 46) { dp = bi; break; }; };
            if (dp > 0 && dp + 1 < len(bn)) {
                let er = gen_enum_variant_rec(ts, bn[0:dp], bn[dp + 1:]);
                if (er.k == K.trec) { base = er; };
            };
        };
        if (base.k == K.trec) { return types.member_field_type(base, dot.key); };
        if (dot.key == "length" && (base.k == K.tarr || base.k == K.tarrfix || base.k == K.tview || base.k == K.tstr || base.k == K.tmap || base.k == K.tset || base.k == K.tnone)) { return { k: K.tlong }; };
        if base.k == K.tnone { return gen_enum(ts, dot.obj) }
    } else if arg.k == K.arrrep {
        return { k: K.tarrfix, of: self(st, ts, before, (arg as ArrRep).v, depth + 1), n: (arg as ArrRep).n }
    } else if arg.k == K.bstr {
        return { k: K.tarr, of: { k: K.tbyte } }
    } else if (arg.k == K.array) {
        let xs = (arg as ArrLit).elems;
        if (len(xs) > 0) {
            let elem = self(st, ts, before, xs[0], depth + 1);
            if (elem.k != K.tnone) { return { k: K.tarr, of: elem }; };
        };
    } else if (arg.k == K.call) {
        let c = arg as Call;
        if c.callee.k == K.dot {
            let dot = c.callee as Dot;
            let recv_t = gen_unwrap_ro(st, ts, self(st, ts, before, dot.obj, depth + 1));
            if dot.key == "view" && len(c.args) == 1 && recv_t.k in [K.tarr, K.tarrfix, K.tview] {
                let shape = c.args[0];
                let rank = 0;
                if shape.k == K.array { rank = len((shape as ArrLit).elems) }
                else {
                    let dims = self(st, ts, before, shape, depth + 1);
                    if dims.k == K.tarrfix { rank = (dims as TFix).n }
                }
                if rank > 0 {
                    let elem = recv_t.k == K.tview ? (recv_t as TFix).of : types.arr_elem_of(recv_t);
                    return types.result_type({k: K.tview, of: elem, n: rank}, {k: K.tshape})
                }
            }
            if (recv_t.k == K.trec) {
                let ft = types.member_field_type(recv_t, dot.key);
                if (ft.k == K.tfunc) { return (ft as TFunc).ret; };
            };
            if dot.key == "map" && len(c.args) == 1 {
                let elem = types.arr_elem_of(recv_t);
                if elem.k != K.tunk {
                    let rt = gen_map_result(st, ts, before, c.args[0], elem, depth + 1);
                    if rt.k != K.tnone { return { k: K.tarr, of: rt } }
                }
            }
            if dot.key in ["filter", "sorted", "sort"] {
                return dot.key == "filter" ? types.filter_result(recv_t) : recv_t
            }
            if dot.key in ["all", "some", "has", "is_empty", "starts_with", "ends_with", "contains"] { return { k: K.tbool } }
            if dot.key in ["len", "index", "index_of", "last_index_of", "count"] { return { k: K.tlong } }
            if dot.key in ["pop", "shift", "deq", "peek", "find"] {
                let elem = types.arr_elem_of(recv_t);
                if elem.k != K.tunk { return { k: K.topt, of: elem } }
            }
            if dot.key in ["get", "remove"] {
                if recv_t.k == K.tmap { return { k: K.topt, of: (recv_t as TMap).of } }
            }
            if dot.key == "reduce" && len(c.args) >= 2 {
                return self(st, ts, before, c.args[1], depth + 1)
            }
            if dot.obj.k == K.id && (dot.obj as Leaf).v == "math" && !gen_is_bound(st, ts, before, "math", arg.line) {
                if dot.key in ["sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "atan2", "exp", "log", "log2", "log10", "pow", "floor", "ceil", "round", "fabs", "hypot", "sinh", "cosh", "tanh"] {
                    return { k: K.tfloat }
                }
                if dot.key in ["abs", "min", "max", "clamp"] && len(c.args) == types.numeric_arity(dot.key) {
                    let res: Type = { k: K.tlong };
                    let ok = true;
                    let arg_ts: [Type] = [];
                    for ai in 0..len(c.args) {
                        let ak = self(st, ts, before, c.args[ai], depth + 1);
                        if (ak.k == K.tnone || !types.is_num_kind(ak)) { ok = false; break; };
                        arg_ts += ak;
                        res = types.type_numeric_result(res, ak);
                    };
                    if (ok) {
                        for ai in 0..len(arg_ts) {
                            let ak = arg_ts[ai];
                            if (!types.tcompat(ak, res) && !(ak.k == K.tlong && gen_is_int_lit(c.args[ai]))) { ok = false; break; };
                        };
                    };
                    if (ok) { return res; };
                }
            }
        }
        if (c.callee.k == K.id) {
            let name = (c.callee as Leaf).v;
            let dr = gen_def_ret(st, ts, before, c, name, depth);
            if (dr.found) { return dr.typ; };
            if (name == "some" && len(c.args) == 1) {
                return { k: K.topt, of: self(st, ts, before, c.args[0], depth + 1) };
            };
            if (name == "unwrap" && len(c.args) == 1) {
                let inner = self(st, ts, before, c.args[0], depth + 1);
                if (inner.k == K.topt) { return (inner as TOf).of; };
            };
            if name == "range" { return { k: K.tarr, of: { k: K.tlong } } }
            if name == "len" { return { k: K.tlong } }
            if name == "sqrtf" { return { k: K.tf32 } }
            if name in ["atomic_add", "atomic_cas", "atomic_min", "atomic_max"] && len(c.args) > 0 {
                let arr = self(st, ts, before, c.args[0], depth + 1);
                if arr.k == K.tarr || arr.k == K.tarrfix || arr.k == K.tview { return types.arr_elem_of(arr) }
            }
            if name in ["chr", "join", "trim", "from_bytes"] { return { k: K.tstr } }
            if name == "bytes" { return { k: K.tarr, of: { k: K.tbyte } } }
            if name == "keys" && len(c.args) == 1 {
                let mt = self(st, ts, before, c.args[0], depth + 1);
                if mt.k == K.tmap { return { k: K.tarr, of: (mt as TMap).key } }
            }
            if name == "values" && len(c.args) == 1 {
                let mt = self(st, ts, before, c.args[0], depth + 1);
                if mt.k == K.tmap { return { k: K.tarr, of: (mt as TMap).of } }
            }
        };
    } else if (arg.k == K.id) {
        let name = (arg as Leaf).v;
        for local in st.locals { if name == local.name { return local.typ } }
        let braces = 0;
        let i = before - 1;
        while (i > 0) {
            if (is_punct(ts, i, "}")) { braces++; }
            else if (is_punct(ts, i, "{") && braces > 0) { braces--; }
            else if (braces == 0 && import_file(ts[i].line) == import_file(arg.line)) {
                if (ts[i].t == K.id && ts[i].v == name) {
                    let decl = ts[i - 1].v == "let" || ts[i - 1].v == "const";
                    let is_param = (ts[i - 1].v == "(" || ts[i - 1].v == ",") && gen_param_seen(ts, i, before);
                    let decl_ok = decl && (gen_decl_eq_pos(ts, i, before) < 0 || gen_after_init(ts, gen_decl_eq_pos(ts, i, before), before));
                    if (is_punct(ts, i + 1, ":") && (decl_ok || is_param)) {
                        let at = i + 2;
                        if (ts[at].v == "readonly" && at + 2 < len(ts) && is_op(ts, at + 2, "<") && gen_lookup(st, gen_scope(st.env, ts[i]), ts[at + 1].v) >= 0) {
                            let end = gen_args(st, ts, at + 2, len(ts) - 1);
                            let alias: [Tok] = [];
                            gen_expand(st, ts, at + 1, end.pos, "", depth + 1, false, alias);
                            alias += ts[len(ts) - 1];
                            return { k: K.treadonly, of: parse_type_full(alias, 0).node };
                        };
                        if is_op(ts, at + 1, "<") && gen_lookup(st, gen_scope(st.env, ts[i]), ts[at].v) >= 0 {
                            let end = gen_args(st, ts, at + 1, len(ts) - 1);
                            let alias: [Tok] = [];
                            gen_expand(st, ts, at, end.pos, "", depth + 1, false, alias);
                            alias += ts[len(ts) - 1];
                            return parse_type_full(alias, 0).node
                        }
                        return parse_type_full(ts, at).node;
                    };
                    if (decl && is_op(ts, i + 1, "=") && gen_after_init(ts, i + 1, before)) {
                        let istart = i + 2;
                        if (istart + 1 < before && ts[istart].t == K.id && is_op(ts, istart + 1, "<") && gen_lookup(st, gen_scope(st.env, ts[istart]), ts[istart].v) >= 0) {
                            let iend = istart;
                            let id = 0;
                            while (iend < before) {
                                if (id == 0 && is_punct(ts, iend, ";")) { break; };
                                if (id == 0 && iend > istart && ts[iend].newline) {
                                    let prev = ts[iend - 1];
                                    let cur = ts[iend];
                                    let prev_cont = prev.t == K.op || is_punct(ts, iend - 1, ",") || is_punct(ts, iend - 1, "(") || is_punct(ts, iend - 1, "[") || is_punct(ts, iend - 1, "{") || is_punct(ts, iend - 1, ".");
                                    let cur_cont = cur.t == K.op || is_punct(ts, iend, ".") || is_punct(ts, iend, "(") || is_punct(ts, iend, "[") || is_punct(ts, iend, ")") || is_punct(ts, iend, "]") || is_punct(ts, iend, "}") || cur.v == "else";
                                    if (!prev_cont && !cur_cont) { break; };
                                };
                                if (is_punct(ts, iend, "(") || is_punct(ts, iend, "[") || is_punct(ts, iend, "{")) { id++; }
                                else if (is_punct(ts, iend, ")") || is_punct(ts, iend, "]") || is_punct(ts, iend, "}")) { if (id > 0) { id--; }; };
                                iend++;
                            };
                            let expanded_init: [Tok] = [];
                            gen_expand(st, ts, istart, iend, "", depth + 1, false, expanded_init);
                            expanded_init += ts[len(ts) - 1];
                            return self(st, ts, i - 1, parse_expr(expanded_init, 0).node, depth + 1);
                        };
                        return self(st, ts, i - 1, parse_expr(ts, i + 2).node, depth + 1);
                    };
                    let is_loop = (ts[i - 1].v == "for" || (ts[i - 1].v == "(" && i >= 2 && ts[i - 2].v == "foreach")) && i + 2 < len(ts) && ts[i + 1].v == "in";
                    if (is_loop) {
                        let pe = parse_expr(ts, i + 2);
                        if (pe.pos < len(ts) && ts[pe.pos].v == "..") { return { k: K.tlong }; };
                        let it = gen_unwrap_ro(st, ts, self(st, ts, i - 1, pe.node, depth + 1));
                        if (it.k == K.tarr || it.k == K.tarrfix || it.k == K.tview) { return types.arr_elem_of(it); };
                        if (it.k == K.tstr) { return { k: K.tbyte }; };
                        if (it.k == K.tmap) { return (it as TMap).key; };
                        if (it.k == K.tset) { return (it as TOf).of; };
                    };
                } else if (is_op(ts, i, "=")) {
                    let k = i - 1;
                    let d = 0;
                    while (k >= 0) {
                        if (is_punct(ts, k, ")") || is_punct(ts, k, "}") || is_punct(ts, k, "]")) { d++; }
                        else if (is_punct(ts, k, "(") || is_punct(ts, k, "{") || is_punct(ts, k, "[")) {
                            if (d == 0) { break; };
                            d--;
                        } else if (d == 0 && (ts[k].v == "let" || ts[k].v == "const")) {
                            if (k + 1 < i && ts[k + 1].t == K.id && (k + 2 == i || is_punct(ts, k + 2, ":"))) { break; };
                            if (gen_pat_binds(ts, k + 1, i, name)) {
                                let is_if_let = k > 0 && ts[k].v == "let" && (ts[k - 1].v == "if" || ts[k - 1].v == "while");
                                let in_scope = is_if_let ? gen_if_let_in_then(ts, i, before) : gen_after_init(ts, i, before);
                                if (in_scope) {
                                    // Check for optional `: Type` annotation between pattern and `=`
                                    let pat_hi = i;
                                    let colon_pos = -1;
                                    let cd = 0;
                                    let ck = i - 1;
                                    while (ck > k) {
                                        if (is_punct(ts, ck, ")") || is_punct(ts, ck, "}") || is_punct(ts, ck, "]")) { cd++; }
                                        else if (is_punct(ts, ck, "(") || is_punct(ts, ck, "{") || is_punct(ts, ck, "[")) { cd--; }
                                        else if (cd == 0 && is_punct(ts, ck, ":")) { colon_pos = ck; break; };
                                        ck--;
                                    };
                                    let subj_t: Type = { k: K.tnone };
                                    if (colon_pos > k) {
                                        pat_hi = colon_pos;
                                        subj_t = parse_type_full(ts, colon_pos + 1).node;
                                    } else {
                                        subj_t = self(st, ts, k, parse_expr(ts, i + 1).node, depth + 1);
                                    };
                                    return gen_extract_pat_type(st, ts, k + 1, pat_hi, name, subj_t);
                                };
                            };
                            break;
                        } else if (d == 0 && (is_punct(ts, k, ";") || is_op(ts, k, "=") || is_op(ts, k, "=>"))) {
                            break;
                        };
                        k--;
                    };
                } else if (ts[i].v == "if") {
                    let fwd = before;
                    let fd = 0;
                    let in_guard = false;
                    while (fwd < len(ts)) {
                        if (is_punct(ts, fwd, "(") || is_punct(ts, fwd, "[") || is_punct(ts, fwd, "{")) { fd++; }
                        else if (is_punct(ts, fwd, ")") || is_punct(ts, fwd, "]") || is_punct(ts, fwd, "}")) {
                            if (fd == 0) { break; };
                            fd--;
                        } else if (fd == 0 && is_op(ts, fwd, "=>")) { in_guard = true; break; }
                        else if (fd == 0 && (is_punct(ts, fwd, ";") || is_punct(ts, fwd, ","))) { break; };
                        fwd++;
                    };
                    if (in_guard) {
                        let k = i - 1;
                        let d = 0;
                        while (k >= 0) {
                            if (is_punct(ts, k, ")") || is_punct(ts, k, "}") || is_punct(ts, k, "]")) { d++; }
                            else if (is_punct(ts, k, "(") || is_punct(ts, k, "{") || is_punct(ts, k, "[")) {
                                if (d == 0) { break; };
                                d--;
                            } else if (d == 0 && (is_punct(ts, k, ",") || is_punct(ts, k, ";") || is_op(ts, k, "=>"))) {
                                break;
                            };
                            k--;
                        };
                        if (gen_pat_binds(ts, k + 1, i, name) && k >= 0 && (is_punct(ts, k, "{") || is_punct(ts, k, ","))) {
                            let mb = k;
                            let md = 0;
                            while (mb > 0) {
                                if (is_punct(ts, mb, "}")) { md++; }
                                else if (is_punct(ts, mb, "{")) { if (md == 0) { break; }; md--; };
                                mb--;
                            };
                            if (mb > 0 && is_punct(ts, mb, "{")) {
                                let mk = mb - 1;
                                let mpd = 0;
                                while (mk >= 0) {
                                    if (is_punct(ts, mk, ")") || is_punct(ts, mk, "]") || is_punct(ts, mk, "}")) { mpd++; }
                                    else if (is_punct(ts, mk, "(") || is_punct(ts, mk, "[") || is_punct(ts, mk, "{")) {
                                        if (mpd == 0) { break; };
                                        mpd--;
                                    } else if (mpd == 0 && ts[mk].v == "match") {
                                        let msubj = self(st, ts, mk, parse_expr(ts, mk + 1).node, depth + 1);
                                        return gen_extract_pat_type(st, ts, k + 1, i, name, msubj);
                                    } else if (mpd == 0 && (is_punct(ts, mk, ";") || is_op(ts, mk, "=") || is_op(ts, mk, "=>"))) {
                                        break;
                                    };
                                    mk--;
                                };
                            };
                        };
                    };
                } else if (is_op(ts, i, "=>") && gen_arrow_seen(ts, i, before)) {
                    let k = i - 1;
                    let d = 0;
                    while (k >= 0) {
                        if (is_punct(ts, k, ")") || is_punct(ts, k, "}") || is_punct(ts, k, "]")) { d++; }
                        else if (is_punct(ts, k, "(") || is_punct(ts, k, "{") || is_punct(ts, k, "[")) {
                            if (d == 0) { break; };
                            d--;
                        } else if (d == 0 && (is_punct(ts, k, ",") || is_punct(ts, k, ";") || is_punct(ts, k, ":") || is_op(ts, k, "=") || is_op(ts, k, "=>"))) {
                            break;
                        };
                        k--;
                    };
                    if (gen_pat_binds(ts, k + 1, i, name)) {
                        // Only treat `=>` as a `match <subj> { ... }` arm when preceded by `{` or `,`
                        // with no unclosed `(` or `[` before the enclosing `{`.
                        let is_match_arm = false;
                        if (k >= 0 && (is_punct(ts, k, "{") || is_punct(ts, k, ","))) {
                            let mb = k;
                            let md = 0;
                            let pd = 0;
                            let aborted = false;
                            while (mb > 0) {
                                if (is_punct(ts, mb, "}")) { md++; }
                                else if (is_punct(ts, mb, "{")) {
                                    if (md == 0) { break; };
                                    md--;
                                } else if (md == 0) {
                                    if (is_punct(ts, mb, ")") || is_punct(ts, mb, "]")) { pd++; }
                                    else if (is_punct(ts, mb, "(") || is_punct(ts, mb, "[")) {
                                        if (pd == 0) { aborted = true; break; };
                                        pd--;
                                    };
                                };
                                mb--;
                            };
                            if (!aborted && mb > 0 && is_punct(ts, mb, "{")) {
                                let mk = mb - 1;
                                let mpd = 0;
                                while (mk >= 0) {
                                    if (is_punct(ts, mk, ")") || is_punct(ts, mk, "]") || is_punct(ts, mk, "}")) { mpd++; }
                                    else if (is_punct(ts, mk, "(") || is_punct(ts, mk, "[") || is_punct(ts, mk, "{")) {
                                        if (mpd == 0) { break; };
                                        mpd--;
                                    } else if (mpd == 0 && ts[mk].v == "match") {
                                        is_match_arm = true;
                                        let msubj = self(st, ts, mk, parse_expr(ts, mk + 1).node, depth + 1);
                                        return gen_extract_pat_type(st, ts, k + 1, i, name, msubj);
                                    } else if (mpd == 0 && (is_punct(ts, mk, ";") || is_op(ts, mk, "=") || is_op(ts, mk, "=>"))) {
                                        break;
                                    };
                                    mk--;
                                };
                            };
                        };
                        if (!is_match_arm) {
                            return gen_lambda_param_type(st, ts, k, i, name, depth);
                        };
                        return { k: K.tnone };
                    };
                };
            };
            i--;
        };
    };
    litt.lit_type(arg)
};

def gen_resolve_args(st: GenState, t: Type, depth: long) -> Type {
    if (depth > 16) { return t; };
    if (t.k == K.tname) {
        let nm = (t as TName).name;
        if (len(nm) >= 4 && nm[0:4] == "$arg") {
            let u = gen_unfold_alias(st, t);
            if (u.k != K.tname || (u as TName).name != nm) { return self(st, u, depth + 1); };
        };
        return t;
    };
    if (t.k == K.topt || t.k == K.tarr || t.k == K.tset || t.k == K.treadonly) {
        return { k: t.k, of: self(st, (t as TOf).of, depth + 1) };
    };
    if (t.k == K.tarrfix || t.k == K.tview) {
        let fx = t as TFix;
        return { k: t.k, n: fx.n, of: self(st, fx.of, depth + 1) };
    };
    if (t.k == K.tmap) {
        let mp = t as TMap;
        return { k: K.tmap, key: self(st, mp.key, depth + 1), of: self(st, mp.of, depth + 1) };
    };
    if (t.k == K.tptr || t.k == K.tmmio) {
        return { k: t.k, to: self(st, (t as TPtr).to, depth + 1) };
    };
    if (t.k == K.trec) {
        let nf: [Field] = [];
        for f in (t as TRec).fields { nf += { ...f, typ: self(st, f.typ, depth + 1) }; };
        return { k: K.trec, fields: nf };
    };
    if (t.k == K.tunion) {
        let nts: [Type] = [];
        for ut in (t as TList).ts { nts += self(st, ut, depth + 1); };
        return { k: K.tunion, ts: nts };
    };
    if (t.k == K.tfunc) {
        let fn = t as TFunc;
        let nargs: [Type] = [];
        for at in fn.args { nargs += self(st, at, depth + 1); };
        return { k: K.tfunc, args: nargs, ret: self(st, fn.ret, depth + 1), eff: fn.eff };
    };
    t
};

def gen_unfold_alias(st: GenState, t: Type) -> Type {
    if (t.k != K.tname) { return t; };
    let nm = (t as TName).name;
    foreach (al in st.aliases) {
        if (al.k == K.typedef && (al as TypeDef).name == nm) {
            let ty = (al as TypeDef).typ;
            if (ty.k != K.tdistinct) { return ty; };
        };
    };
    foreach (jb in st.jobs) {
        if (jb.name == nm && jb.decl.kind == "type" && jb.decl.head.v != "distinct") {
            let td = jb.decl;
            let eq = 0;
            while (eq < len(td.body) && !is_op(td.body, eq, "=")) { eq++; };
            if (eq + 1 < len(td.body)) {
                let sub: [Tok] = [];
                for k in eq + 1..len(td.body) {
                    let tk = td.body[k];
                    let replaced = false;
                    if (tk.t == K.id) {
                        for pi in 0..len(jb.args) {
                            if (tk.v == jb.args[pi].param) {
                                sub += { ...tk, t: K.id, v: jb.args[pi].arg };
                                replaced = true;
                                break;
                            };
                        };
                    };
                    if (!replaced) { sub += tk; };
                };
                sub += { ...jb.at, t: K.eof, v: "" };
                let parsed = parse_type_full(sub, 0);
                if (parsed.node.k != K.tdistinct) { return parsed.node; };
            };
        };
    };
    foreach (dl in st.decls) {
        foreach (nd in dl.nodes) {
            if (nd.k == K.typedef && (nd as TypeDef).name == nm) {
                let ty = (nd as TypeDef).typ;
                if (ty.k != K.tdistinct) { return ty; };
            };
        };
    };
    t
};

def gen_subst_type(t: Type, params: [str], found: [str]) -> Type {
    if (t.k == K.tname) {
        let nm = (t as TName).name;
        for i in 0..len(params) {
            if (nm == params[i] && found[i] != "") {
                let toks = lexer.tokenize(found[i]);
                return parse_type_full(toks, 0).node;
            };
        };
        return t;
    };
    if (t.k == K.tarr || t.k == K.tset || t.k == K.topt || t.k == K.treadonly) {
        return { k: t.k, of: self((t as TOf).of, params, found) };
    };
    if (t.k == K.tmap) {
        let m = t as TMap;
        return { k: K.tmap, key: self(m.key, params, found), of: self(m.of, params, found) };
    };
    if (t.k == K.tfunc) {
        let f = t as TFunc;
        let na: [Type] = [];
        foreach (a in f.args) { na += self(a, params, found); };
        return { k: K.tfunc, args: na, ret: self(f.ret, params, found), eff: f.eff };
    };
    t
};

def gen_parse_formal(st: GenState, d: GenTemplate, body: [Tok], at: long) -> PType {
    if (at + 1 < len(body) && body[at].t == K.id && is_op(body, at + 1, "<")) {
        let ix = gen_lookup(st, d.scope, body[at].v);
        if (ix >= 0 && st.decls[ix].head.v == "type") {
            let td = st.decls[ix];
            let ga = gen_args(st, body, at + 1, len(body));
            if (len(ga.args) == len(td.params)) {
                let eq = 0;
                while (eq < len(td.body) && !is_op(td.body, eq, "=")) { eq++; };
                if (eq + 1 < len(td.body)) {
                    let sub: [Tok] = [];
                    for k in eq + 1..len(td.body) {
                        let tk = td.body[k];
                        let replaced = false;
                        if (tk.t == K.id) {
                            for pi in 0..len(td.params) {
                                if (tk.v == td.params[pi]) {
                                    foreach (at_tok in ga.args[pi]) { sub += at_tok; };
                                    replaced = true;
                                    break;
                                };
                            };
                        };
                        if (!replaced) { sub += tk; };
                    };
                    sub += { ...body[at], t: K.eof, v: "" };
                    let parsed = parse_type_full(sub, 0);
                    if (parsed.node.k != K.tdistinct) {
                        return { node: parsed.node, pos: ga.pos };
                    };
                };
            };
        };
    };
    parse_type_full(body, at)
};

def gen_let_want(st: GenState, ts: [Tok], before: long) -> Type {
    let i = before - 1;
    if (i < 3 || !is_op(ts, i, "=")) { return { k: K.tnone }; };
    let eq = i;
    let depth = 0;
    i--;
    while (i >= 2) {
        if (is_punct(ts, i, ")") || is_punct(ts, i, "]") || is_punct(ts, i, "}")) { depth++; }
        else if (is_punct(ts, i, "(") || is_punct(ts, i, "[") || is_punct(ts, i, "{")) {
            if (depth == 0) { break; };
            depth--;
        } else if (depth == 0 && is_punct(ts, i, ";")) { break; }
        else if (depth == 0 && is_punct(ts, i, ":") && ts[i - 1].t == K.id && (ts[i - 2].v == "let" || ts[i - 2].v == "const")) {
            let seg = ts[i + 1:eq];
            seg += { ...ts[eq], t: K.eof, v: "" };
            return parse_type_full(seg, 0).node;
        };
        i--;
    };
    { k: K.tnone }
};

def gen_constrain(st: GenState, ts: [Tok], d: GenTemplate, got: Type, want: Type, found: [str], at: Tok) -> void {
    if (got.k == K.tnone) { return; };
    if (want.k == K.tname) {
        let nm = (want as TName).name;
        let pi = gen_param_index(d.params, nm);
        if (pi >= 0) {
            let rg = gen_resolve_args(st, got, 0);
            let spelling = types.tstr(rg);
            if (found[pi] != "" && found[pi] != spelling) {
                if ((found[pi] == "long" && spelling == "float") || (found[pi] == "float" && spelling == "long")) {
                    found[pi] = "float";
                } else {
                    gen_error(st, at, "ambiguous type argument '" + nm + "' for '" + d.name + "': " + found[pi] + " and " + spelling);
                };
            } else {
                found[pi] = spelling;
            };
        } else {
            let uw = gen_unfold_type(st, ts, want);
            if (uw.k != K.tname) { self(st, ts, d, got, uw, found, at); };
        };
    } else if (got.k == K.tname && gen_unfold_type(st, ts, got).k != K.tname) {
        self(st, ts, d, gen_unfold_type(st, ts, got), want, found, at);
    } else if (want.k == K.treadonly) {
        let inner = if (got.k == K.treadonly) { (got as TOf).of } else { got };
        self(st, ts, d, inner, (want as TOf).of, found, at);
    } else if (got.k == want.k && (got.k == K.tarr || got.k == K.tset || got.k == K.topt)) {
        self(st, ts, d, (got as TOf).of, (want as TOf).of, found, at);
    } else if (got.k == want.k && got.k in [K.tarrfix, K.tview]) {
        self(st, ts, d, (got as TFix).of, (want as TFix).of, found, at);
    } else if (got.k == K.tmap && want.k == K.tmap) {
        self(st, ts, d, (got as TMap).key, (want as TMap).key, found, at);
        self(st, ts, d, (got as TMap).of, (want as TMap).of, found, at);
    } else if (got.k == K.trec && want.k == K.trec) {
        let gfs = (got as TRec).fields;
        let wfs = (want as TRec).fields;
        foreach (wf in wfs) {
            foreach (gf in gfs) {
                if (gf.name == wf.name) { self(st, ts, d, gf.typ, wf.typ, found, at); };
            };
        };
    } else if (got.k == K.tfunc && want.k == K.tfunc) {
        let gf = got as TFunc;
        let wf = want as TFunc;
        let m = if (len(gf.args) < len(wf.args)) { len(gf.args) } else { len(wf.args) };
        for i in 0..m { self(st, ts, d, gf.args[i], wf.args[i], found, at); };
        self(st, ts, d, gf.ret, wf.ret, found, at);
    } else if (want.k == K.tunion) {
        let wts = (want as TList).ts;
        if (got.k == K.tunion) {
            let gts = (got as TList).ts;
            let used_g: [bool] = [];
            let used_w: [bool] = [];
            for _ in 0..len(gts) { used_g += false; };
            for _ in 0..len(wts) { used_w += false; };
            // First cancel out concrete (non-parametric) want members regardless of order
            for wi in 0..len(wts) {
                let wm = wts[wi];
                if (gen_mentions_param(st, ts, wm, d.params, 0)) { continue; };
                let uw = gen_unfold_type(st, ts, wm);
                for gi in 0..len(gts) {
                    if (used_g[gi]) { continue; };
                    let ug = gen_unfold_type(st, ts, gts[gi]);
                    if (types.teq(ug, uw)) { used_w[wi] = true; used_g[gi] = true; break; };
                };
            };
            // Then match remaining parametric want members against remaining got members
            let rem_gts: [Type] = [];
            for gi in 0..len(gts) { if (!used_g[gi]) { rem_gts += gts[gi]; }; };
            let rem_pwi: [long] = [];
            for wi in 0..len(wts) {
                if (!used_w[wi] && gen_mentions_param(st, ts, wts[wi], d.params, 0)) { rem_pwi += wi; };
            };
            if (len(rem_gts) > 0 && len(rem_pwi) == 1 && wts[rem_pwi[0]].k == K.tname && gen_param_index(d.params, (wts[rem_pwi[0]] as TName).name) >= 0) {
                let combined: Type = if (len(rem_gts) == 1) { rem_gts[0] } else { { k: K.tunion, ts: rem_gts } };
                self(st, ts, d, combined, wts[rem_pwi[0]], found, at);
            } else if (len(rem_gts) > 0 && len(rem_gts) == len(rem_pwi)) {
                for ri in 0..len(rem_pwi) {
                    self(st, ts, d, rem_gts[ri], wts[rem_pwi[ri]], found, at);
                };
            };
        } else {
            let ugot = gen_unfold_type(st, ts, got);
            let exact = false;
            for wm in wts {
                if (!gen_mentions_param(st, ts, wm, d.params, 0)) {
                    let uw = gen_unfold_type(st, ts, wm);
                    if (types.teq(ugot, uw)) { exact = true; break; };
                };
            };
            if (!exact) {
                let param_ms: [Type] = [];
                for wm in wts {
                    if (!gen_mentions_param(st, ts, wm, d.params, 0)) { continue; };
                    let uwm = wm;
                    if (uwm.k == K.tname && gen_param_index(d.params, (uwm as TName).name) < 0) {
                        uwm = gen_unfold_type(st, ts, uwm);
                    };
                    if (uwm.k == K.tname && gen_param_index(d.params, (uwm as TName).name) >= 0) {
                        param_ms += uwm;
                    } else if (uwm.k == K.treadonly) {
                        param_ms += uwm;
                    } else if (uwm.k == ugot.k && (uwm.k == K.tarr || uwm.k == K.tarrfix || uwm.k == K.tview || uwm.k == K.topt || uwm.k == K.trec || uwm.k == K.tmap || uwm.k == K.tset || uwm.k == K.tptr || uwm.k == K.tmmio || uwm.k == K.tfunc)) {
                        param_ms += uwm;
                    };
                };
                if (len(param_ms) == 1) { self(st, ts, d, got, param_ms[0], found, at); };
            };
        };
    };
};

def gen_inferred(st: GenState, d: GenTemplate, ts: [Tok], start: long, open: long, reference: Type) -> GenArgs {
    let found: [str] = [];
    for i in 0..len(d.params) { found += ""; };
    let actual: ParsedArgs = { args: [], names: [], sites: [], pos: open };
    let inputs: [Type] = [];
    if reference.k == K.tfunc { inputs = (reference as TFunc).args }
    else {
        // Check for nested explicit generic call arguments `fname<T...>(...)`
        // that parse_args would misparse as `<`/`>` comparisons.
        let close = gen_close(ts, open + 1, len(ts));
        if close == len(ts) {
            gen_error(st, ts[open], "expected ')' to close generic call to '" + d.name + "'");
            return { args: [], pos: open, tail: "" }
        }
        let has_nested_gen = false;
        let scan = open + 1;
        while (scan + 1 < close) {
            if (ts[scan].t == K.id && is_op(ts, scan + 1, "<") && gen_lookup(st, gen_scope(st.env, ts[scan]), ts[scan].v) >= 0) {
                has_nested_gen = true;
                break;
            };
            scan++;
        };
        if (has_nested_gen) {
            let expanded_args: [Tok] = [];
            gen_expand(st, ts, open + 1, close, "", 1, false, expanded_args);
            expanded_args += ts[close];
            expanded_args += ts[len(ts) - 1];
            actual = parse_args(expanded_args, 0);
        } else { actual = parse_args(ts, open + 1) }
        for arg in actual.args {
            inputs += arg.k == K.func ? { k: K.tnone } : gen_actual(st, ts, start, arg, 0)
        }
    }
    // A template's own T must not resolve to an enclosing caller's T.
    let saved = gen_bindings;
    gen_bindings = [];
    let formals: [Type] = [];
    let pos = 1;
    for i in 0..len(inputs) {
        if (i < len(actual.names) && actual.names[i] != "") {
            pos = 1;
            while (pos + 2 < len(d.body) && is_punct(d.body, pos + 1, ":") && d.body[pos].v != actual.names[i]) {
                pos = gen_parse_formal(st, d, d.body, pos + 2).pos + 1;
            };
            if (pos + 2 >= len(d.body) || !is_punct(d.body, pos + 1, ":")) { break; };
        };
        if (pos + 2 >= len(d.body) || !is_punct(d.body, pos + 1, ":")) { break; };
        let formal = gen_parse_formal(st, d, d.body, pos + 2);
        formals += formal.node;
        pos = formal.pos + 1;
    };
    // Pass 1: non-lambda arguments first (handles applyRev(x => x > 0, 3)).
    for i in 0..len(formals) {
        if (i < len(actual.args) && actual.args[i].k == K.func) { continue; };
        let at = ts[start];
        if i < len(actual.args) { at = { ...at, line: actual.args[i].line, col: actual.args[i].col } }
        gen_constrain(st, ts, d, inputs[i], formals[i], found, at);
    };
    // Pass 2: multi-pass lambda inference (handles mapVal & chained pipe).
    if (reference.k != K.tfunc) {
        for round in 0..len(formals) {
            let progress = false;
            for i in 0..len(formals) {
                if (i >= len(actual.args) || actual.args[i].k != K.func || formals[i].k != K.tfunc) { continue; };
                let fn = actual.args[i] as Func;
                let wf = gen_subst_type(formals[i], d.params, found) as TFunc;
                let locals: [Field] = st.locals[:];
                let ptypes: [Type] = [];
                for k in 0..len(fn.params) {
                    let pt: Type = { k: K.tnone };
                    if (k < len(fn.ptypes) && fn.ptypes[k].k != K.tnone) { pt = fn.ptypes[k]; }
                    else if (k < len(wf.args)) { pt = wf.args[k]; };
                    ptypes += pt;
                    if (pt.k != K.tnone) { locals += { name: fn.params[k], typ: pt, opt: false }; };
                };
                let rt = if (fn.ret.k != K.tnone) { fn.ret } else { gen_actual({ ...st, locals: locals }, ts, start, fn.body, 0) };
                let fgot: Type = { k: K.tfunc, args: ptypes, ret: rt, eff: fn.eff };
                let before_f = found[:];
                let at = { ...ts[start], line: actual.args[i].line, col: actual.args[i].col };
                gen_constrain(st, ts, d, fgot, formals[i], found, at);
                for fi in 0..len(found) { if (found[fi] != before_f[fi]) { progress = true; }; };
            };
            if (!progress) { break; };
        };
    };
    // Pass 3: return-type-only inference from `let x: Target = f()`.
    let missing = false;
    for i in 0..len(found) { if (found[i] == "") { missing = true; }; };
    if (missing && reference.k != K.tfunc) {
        let want_ret = gen_let_want(st, ts, start);
        if (want_ret.k != K.tnone) {
            let rp = 0;
            let pdepth = 0;
            while (rp < len(d.body)) {
                if (is_punct(d.body, rp, "(")) { pdepth++; }
                else if (is_punct(d.body, rp, ")")) {
                    pdepth--;
                    if (pdepth == 0) { rp++; break; };
                };
                rp++;
            };
            while (rp < len(d.body) && parser.promise_bit(d.body[rp].v) != 0) { rp++; };
            if (rp + 1 < len(d.body) && is_op(d.body, rp, "->")) {
                let ret_formal = gen_parse_formal(st, d, d.body, rp + 1).node;
                gen_constrain(st, ts, d, want_ret, ret_formal, found, ts[start]);
            };
        };
    };
    // G4 Option B: if a record literal satisfies a record constraint with omitted optional fields, coerce T to the bound.
    for i in 0..len(found) {
        if (found[i] != "" && i < len(d.bounds) && d.bounds[i].k == K.tname) {
            let bname = (d.bounds[i] as TName).name;
            if (!(bname in ["Ordered", "Number", "Integer"]) && found[i].starts_with("{")) {
                let rec_toks = lexer.tokenize(found[i]);
                let rec_t = parse_type_full(rec_toks, 0).node;
                if (rec_t.k == K.trec) {
                    // Check if bound type definition in ts is a record with optional fields
                    for ti in 1..len(ts) - 3 {
                        if (ts[ti].v == bname && ts[ti - 1].v == "type" && is_op(ts, ti + 1, "=")) {
                            let bt = parse_type_full(ts, ti + 2).node;
                            if (bt.k == K.trec) {
                                let bfs = (bt as TRec).fields;
                                let rfs = (rec_t as TRec).fields;
                                let has_opt = bfs.some(bf => bf.opt);
                                let fits = has_opt && bfs.all(bf => (bf.opt && !rfs.some(rf => rf.name == bf.name)) || rfs.some(rf => rf.name == bf.name && (types.teq(bf.typ, rf.typ) || (bf.opt && types.opt_wraps(rf.typ, bf.typ)))));
                                let subset = rfs.all(rf => bfs.some(bf => bf.name == rf.name));
                                if (fits && subset) { found[i] = bname; };
                            };
                            break;
                        };
                    };
                };
            };
        };
    };
    gen_bindings = saved;
    let args: [[Tok]] = [];
    for i in 0..len(found) {
        if (found[i] == "") {
            gen_error(st, ts[start], "missing type argument '" + d.params[i] + "' for '" + d.name + "' (cannot infer from arguments)");
            break;
        };
        if found[i].contains("$") {
            let safe = found[i].replace("$", "__YCC_DOLLAR__");
            let tokens = lexer.tokenize(safe);
            let fixed: [Tok] = [];
            for ti in 0..len(tokens) - 1 {
                let tk = tokens[ti];
                if (tk.v.contains("__YCC_DOLLAR__")) { tk = { ...tk, v: tk.v.replace("__YCC_DOLLAR__", "$") }; };
                fixed += tk;
            };
            args += [fixed];
            continue
        }
        let tokens = lexer.tokenize(found[i]);
        args += [tokens[:len(tokens) - 1]];
    };
    { args: args, pos: open, tail: "" }
};

// A single ordinary declaration can provide either a function parameter
// or a mapper result. Leave ambiguous names for overload resolution.
def gen_named_function(ts: [Tok], name: str) -> Node {
    let absent: Node = { eid: 0, k: K.void, line: 0, col: 0 };
    let start = -1;
    for i in 1..len(ts) - 2 {
        if ts[i].v != name || ts[i - 1].v != "def" || !is_punct(ts, i + 1, "(") { continue }
        if start >= 0 { return absent }
        start = i - 1
    }
    if start < 0 { return absent }
    let decl = parse_stmt(ts, start).node;
    if decl.k != K.decl { return absent };
    (decl as Decl).v
}

// When a later callback consumes a map, use a declared result or
// infer a simple expression under the mapper's input types.
def gen_map_result(st: GenState, ts: [Tok], before: long, fn: Node, elem: Type, depth: long) -> Type {
    let index_type: Type = { k: K.tlong };
    let unknown: Type = { k: K.tnone };
    if fn.k == K.id {
        let name = (fn as Leaf).v;
        let ix = gen_lookup(st, gen_scope(st.env, ts[before]), name);
        if ix < 0 { fn = gen_named_function(ts, name) }
        else {
            let d = st.decls[ix];
            if d.multiple || d.head.v != "def" { return unknown }
            let tokens = [d.head] + d.body;
            tokens += { ...d.head, t: K.eof, v: "" };
            let saved = gen_bindings;
            gen_bindings = [];
            fn = parse_expr(tokens, 0).node;
            gen_bindings = saved
        }
    }
    if fn.k != K.func { return unknown }
    let f = fn as Func;
    if f.ret.k != K.tnone {
        for i in 0..len(f.ptypes) {
            let t = f.ptypes[i];
            if t.k == K.tname && f.ret.k == K.tname && (f.ret as TName).name == (t as TName).name {
                return i == 0 ? elem : index_type
            }
        }
        return f.ret
    }
    if f.body.k != K.block || len((f.body as Block).stmts) != 1 { return unknown }
    let locals: [Field] = [];
    for i in 0..len(f.params) {
        let t = f.ptypes[i];
        if t.k == K.tnone || t.k == K.tname { t = i == 0 ? elem : index_type }
        locals += { name: f.params[i], typ: t, opt: false }
    }
    gen_actual({ ...st, locals: locals }, ts, before, (f.body as Block).stmts[0], depth + 1)
}

// Walk back over a postfix receiver, skipping complete argument and
// index lists. Parse just that receiver, without the method being inferred.
def gen_receiver(st: GenState, ts: [Tok], end: long) -> Type {
    let i = end - 1;
    while i >= 0 {
        if is_punct(ts, i, ")") || is_punct(ts, i, "]") {
            let depth = 1;
            while i > 0 && depth > 0 {
                i--;
                if is_punct(ts, i, ")") || is_punct(ts, i, "]") { depth++ }
                if is_punct(ts, i, "(") || is_punct(ts, i, "[") { depth-- }
            }
            if i > 0 && (ts[i - 1].t == K.id || is_punct(ts, i - 1, "]") || is_punct(ts, i - 1, ")")) {
                i--;
                continue
            }
        }
        if i < 2 || !is_op(ts, i - 1, ".") { break }
        i -= 2
    }
    if i < 0 { return { k: K.tnone } }
    let part = ts[i:end];
    part += { ...ts[end], t: K.eof, v: "" };
    let r = parse_expr(part, 0);
    if r.pos != len(part) - 1 { return { k: K.tnone } }
    gen_actual(st, ts, i, r.node, 0)
}

// Ordinary calls can also supply an exact callback signature. Require
// one unambiguous declaration and count only top-level argument commas.
def gen_parameter(ts: [Tok], at: long) -> Type {
    let unknown: Type = { k: K.tnone };
    let open = at - 1;
    let depth = 0;
    let arg = 0;
    while open > 0 {
        let t = ts[open];
        if t.t == K.punct {
            if depth == 0 && t.v == "(" { break }
            if depth == 0 && t.v == "," { arg++ }
            if t.v == ")" || t.v == "]" || t.v == "}" { depth++ }
            if t.v == "(" || t.v == "[" || t.v == "{" { depth-- }
            if depth < 0 || (depth == 0 && t.v == ";") { return unknown }
        }
        open--
    }
    if open < 1 || ts[open - 1].t != K.id { return unknown }
    let fn = gen_named_function(ts, ts[open - 1].v);
    if fn.k != K.func || arg >= len((fn as Func).ptypes) { return unknown };
    (fn as Func).ptypes[arg]
}

// Supply the same inputs as typeof_arr_method. gen_inferred consumes
// only as many as the template declares (the index is optional).
def gen_callback(st: GenState, ts: [Tok], at: long, after: long) -> Type {
    let unknown: Type = { k: K.tnone };
    if at < 4 || !is_punct(ts, at - 1, "(") || !is_op(ts, at - 3, ".") { return gen_parameter(ts, at) }
    let key = ts[at - 2].v;
    if !(key in ["map", "filter", "foreach", "all", "some", "find", "reduce", "sort", "sorted"]) { return unknown }
    let arr = gen_receiver(st, ts, at - 3);
    if arr.k != K.tarr && arr.k != K.tarrfix { return unknown }
    let elem = types.arr_elem_of(arr);
    let inputs: [Type] = [elem, { k: K.tlong }];
    if key == "sort" || key == "sorted" { inputs[1] = elem }
    if key == "reduce" {
        if !is_punct(ts, after, ",") { return unknown }
        inputs[0] = gen_actual(st, ts, at, parse_expr(ts, after + 1).node, 0);
        inputs[1] = elem
    }
    { k: K.tfunc, args: inputs, ret: unknown, eff: 0 }
}

// A directly annotated binding supplies the argument types of a generic
// function reference. The return type never drives specialization.
def gen_reference(ts: [Tok], at: long) -> Type {
    let i = at - 2;
    while i >= 2 && !is_punct(ts, i, ";") && !is_op(ts, i, "=") {
        if is_punct(ts, i, ":") && ts[i - 1].t == K.id && (ts[i - 2].v == "let" || ts[i - 2].v == "const") {
            let r = parse_type_full(ts, i + 1);
            if r.pos == at - 1 && r.node.k == K.tfunc { return r.node }
            break
        }
        i--
    }
    { k: K.tnone }
}

// Only declared templates consume angle brackets. A comparison, shift,
// literal, or another parser form (e.g. json.decode<T>) keeps its tokens.
// For `let x: Owner<A, B> = new Owner(...)`, extract raw token slices `[A, B]`.
def gen_new_target(st: GenState, ts: [Tok], new_pos: long, owner_name: str, expected_n: long) -> [[Tok]] {
    let empty: [[Tok]] = [];
    if (new_pos < 3 || !is_op(ts, new_pos - 1, "=")) { return empty; };
    let i = new_pos - 2;
    while (i >= 2 && !is_punct(ts, i, ";") && !is_punct(ts, i, "{") && !is_punct(ts, i, "}")) {
        if (is_punct(ts, i, ":") && ts[i - 1].t == K.id && (ts[i - 2].v == "let" || ts[i - 2].v == "const")) {
            let tpos = i + 1;
            if (tpos + 2 < new_pos && ts[tpos].t == K.id && is_op(ts, tpos + 1, ".") && ts[tpos + 2].t == K.id) { tpos += 2; };
            if (ts[tpos].t == K.id && ts[tpos].v == owner_name && is_op(ts, tpos + 1, "<")) {
                let trial: GenState = { ...st, errors: [] };
                let parsed = gen_args(trial, ts, tpos + 1, new_pos - 1);
                if (len(trial.errors) == 0 && len(parsed.args) == expected_n) { return parsed.args; };
            };
            break;
        };
        i--;
    };
    empty
};

def gen_expand(st: GenState, ts: [Tok], lo: long, hi: long, scope: str, depth: long, check_only: bool, out: [Tok]) -> void {
    let p = lo;
    while (p < hi && len(st.errors) == 0) {
        let t = ts[p];
        if (!check_only && t.t == K.id && t.v == "new" && p + 2 < hi && ts[p + 1].t == K.id) {
            let np = p + 1;
            let nq = np;
            if (nq + 2 < hi && is_op(ts, nq + 1, ".") && ts[nq + 2].t == K.id) { nq += 2; };
            if (nq + 1 < hi && is_punct(ts, nq + 1, "(")) {
                let nm = ts[nq].v;
                let ns = scope == "" ? gen_scope(st.env, ts[np]) : scope;
                if (np != nq) { ns = ts[np].v in st.env.flat ? "" : ts[np].v; };
                let mapped = if (import_advanced) { import_binding(ts[np].line, if (np == nq) { nm } else { ts[np].v + "." + nm }) } else { "" };
                if (mapped != "") {
                    let cut = index_of(mapped, ".");
                    ns = if (cut < 0) { "" } else { mapped[:cut] };
                    nm = mapped[cut + 1:];
                };
                let ix = gen_lookup(st, ns, nm);
                if (ix < 0 && np == nq && ns != "") { ix = gen_lookup(st, "", nm); };
                if (ix >= 0 && st.decls[ix].kind == "type") {
                    let d = st.decls[ix];
                    let inferred_args = gen_new_target(st, ts, p, d.name, len(d.params));
                    if (len(inferred_args) == 0) {
                        foreach (c in st.decls) {
                            if (c.kind != "ctor" || c.scope != d.scope || c.owner != d.name) { continue; };
                            let trial: GenState = { ...st, errors: [] };
                            let r = gen_inferred(trial, c, ts, np, nq + 1, { k: K.tnone });
                            if (len(trial.errors) == 0 && len(r.args) == len(d.params)) {
                                inferred_args = r.args;
                                break;
                            };
                        };
                    };
                    if (len(inferred_args) == len(d.params)) {
                        let inputs: [[Tok]] = [];
                        foreach (arg in inferred_args) {
                            let inner: [Tok] = [];
                            self(st, arg, 0, len(arg), scope, depth, false, inner);
                            inputs += [inner];
                        };
                        out += t;
                        if (!d.library && np != nq && ns != "") { out += ts[np]; out += ts[np + 1]; };
                        let name = gen_instance(st, d, inputs, ts[np], depth);
                        if (!d.library && np == nq && mapped != "" && ns != "") { name = ns + "." + name; };
                        out += { ...ts[nq], v: name };
                        p = nq + 1;
                        continue;
                    };
                };
            };
        };
        let q = p;
        if (t.t == K.id && p + 3 < hi && is_op(ts, p + 1, ".") && ts[p + 2].t == K.id) { q += 2; };
        let implicit = q + 1 < hi && is_punct(ts, q + 1, "(");
        let callback = p >= 2 && (is_punct(ts, p - 1, "(") || is_punct(ts, p - 1, ","))
            && (is_punct(ts, q + 1, ")") || is_punct(ts, q + 1, ","));
        let ref = p > 0 && (callback || is_op(ts, p - 1, "=")) && !implicit && !is_op(ts, q + 1, "<");
        if (t.t != K.id || q + 1 >= hi || (!ref && !implicit && !is_op(ts, q + 1, "<")) || (p > lo && is_op(ts, p - 1, "."))) {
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
        let reference: Type = { k: K.tnone };
        if ref {
            if check_only || d.head.v != "def" { out += t; p++; continue }
            reference = callback ? gen_callback(st, ts, p, q + 1) : gen_reference(ts, p);
            if reference.k != K.tfunc { out += t; p++; continue }
            implicit = true
        }
        if (implicit && (d.kind != "def" || check_only || (p > 0 && ts[p - 1].v == "def") || (p == q && gen_is_bound_after(st, ts, p, nm, t.line, d.id.line)))) { out += t; p++; continue; };
        if (!d.library) {
            let problem = private_member(import_file(d.id.line), d.name, t.line);
            if (problem != "") { gen_error(st, t, problem); return; };
        };
        // Infer each generic signature independently. A failed inference
        // removes only that candidate, never the concrete declarations.
        if d.multiple && !check_only && (implicit || st.decls.some(g =>
            g.name == nm && g.scope == d.scope && g.start != d.start)) {
            let choice = nm + (implicit ? "$pick" : "$pickExplicit");
            let explicit: GenArgs = { args: [], pos: q + 1, tail: "" };
            if !implicit { explicit = gen_args(st, ts, q + 1, hi) }
            for other in st.decls {
                if other.name != nm || other.scope != d.scope { continue }
                let trial: GenState = { ...st, errors: [] };
                let inferred = implicit ? gen_inferred(trial, other, ts, p, q + 1, reference) : explicit;
                if len(trial.errors) != 0 || len(inferred.args) != len(other.params) { continue }
                let inputs: [[Tok]] = [];
                for arg in inferred.args {
                    let inner: [Tok] = [];
                    self(st, arg, 0, len(arg), scope, depth, false, inner);
                    inputs += [inner]
                }
                let member = gen_instance(st, other, inputs, t, depth, true);
                choice += ":" + member
            }
            if p != q { out += t; out += ts[p + 1] }
            if mapped != "" && p == q { choice = import_qualified(ns, choice) }
            out += { ...ts[q], v: choice };
            if explicit.tail != "" { out += { ...ts[explicit.pos - 1], v: explicit.tail } }
            p = explicit.pos;
            continue
        }
        let r = if (implicit) { gen_inferred(st, d, ts, p, q + 1, reference) } else { gen_args(st, ts, q + 1, hi) };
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
    let ts: [Tok] = [d.head];
    if (d.kind == "ctor") {
        ts += { ...d.id, v: "new" };
        ts += { ...d.id, v: name };
    } else if (d.kind != "method") {
        ts += { ...d.id, v: name };
    };
    let body = d.body;
    if (d.library) {
        // Pack templates have no source file in this unit. Their nested uses
        // and their declarations must belong to the same consuming module.
        for i in 0..len(ts) { ts[i] = {...ts[i], line: at.line, col: at.col}; };
        let local: [Tok] = [];
        for i in 0..len(body) {
            let t = body[i];
            let v = t.v;
            // A package qualifier inside a library body is lexical. Mark
            // it before substituting any caller tokens. Bare recursive
            // template references still resolve in d.scope as usual.
            if t.t == K.id && v == d.scope && is_op(body, i + 1, ".") && (i == 0 || !is_op(body, i - 1, ".")) {
                v = "#std#" + v
            }
            local += { ...t, v, line: at.line, col: at.col };
        }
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

def gen_result_name(nm: str) -> bool { nm in parser.result_type_names() }

def specialize(ts: [Tok], env: GenericEnv) -> GenProgram {
    // The ordinary path scans once, with no copy of the token stream.
    let user = false;
    let result = false;
    for i in 1..len(ts) {
        if (ts[i].t != K.op || ts[i].v != "<" || ts[i - 1].t != K.id) { continue; };
        let nm = ts[i - 1].v;
        if (i >= 2 && (ts[i - 2].v == "type" || ts[i - 2].v == "def" || ts[i - 2].v == "new" || ts[i - 2].v == ":")) { user = true; };
        if gen_result_name(nm) { result = true }
    };
    if (!user && !result && len(env.libs) == 0) { return { toks: ts, inserts: [] }; };
    let st: GenState = { env: env, decls: [], jobs: [], aliases: [], instances: nameix_new(16), arguments: nameix_new(16), locals: [], errors: [], budget: 1000000 };
    if (user) { gen_collect(st, ts, ""); };
    let nuser = len(st.decls);
    if nuser > 0 {
        for i in 0..len(ts) - 2 {
            if ts[i].t != K.kw || ts[i].v != "def" || !is_punct(ts, i + 2, "(") { continue }
            let at = gen_lookup(st, gen_scope(env, ts[i]), ts[i + 1].v);
            if at >= 0 { st.decls[at].multiple = true }
        }
    }
    // A library template can introduce Result even when the caller only
    // matches the inferred value (e.g. ffi.callback<F>(fn)).
    for lib in env.libs {
        if result { break }
        for i in 1..len(lib.tokens) {
            if lib.tokens[i].v == "<" && gen_result_name(lib.tokens[i-1].v) {
                result = true;
                break
            }
        }
    }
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
        let parsed = gen_parse_decl(st, d, job.name, job.at, job.depth + 1, false);
        let bprefix = job.opt_bound ? "$optbound" : "$bound";
        let btarget = (job.decl.kind == "ctor" || job.decl.kind == "method") && parsed.k == K.decl ? (parsed as Decl).name : job.name;
        for i in 0..len(d.params) {
            if d.bounds[i].k == K.tnone { continue }
            // Resolve both aliases in the same module as the specialization.
            let arg: Type = { k: K.tname, name: job.args[i].arg };
            let bound = d.bounds[i];
            d.nodes += { eid: 0, k: K.typedef, name: bprefix + btarget + ":" + d.params[i],
                typ: { k: K.tfunc, args: [arg], ret: bound, eff: 0 }, line: d.id.line, col: d.id.col }
        }
        // Resolve the success payload after substitutions and aliases.
        // The private marker never appears on a user-written record.
        if parsed.k == K.typedef && d.library && (d.name == "Result" || d.name == "Ok") {
            let ty = (parsed as TypeDef).typ;
            let ok = ty.k == K.tunion ? (ty as TList).ts[0] : ty;
            (ok as TRec).fields[0].name = "$resultValue";
        }
        d.nodes += parsed;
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

export { specialize, gen_named_type, GenLibrary, GenericEnv, GenProgram };
