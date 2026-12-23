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

def gen_actual(st: GenState, ts: [Tok], before: long, arg: Node, depth: long) -> Type {
    if (depth > 32) { return { k: K.tnone }; };
    if (arg.k == K.cast) { return (arg as Narrow).typ; };
    if (arg.k == K.bin) {
        let bin = arg as Bin;
        let l = self(st, ts, before, bin.l, depth + 1);
        let r = self(st, ts, before, bin.r, depth + 1);
        if l.k in [K.tname, K.trec, K.tunion] || r.k in [K.tname, K.trec, K.tunion] {
            let made = gen_operator(ts, bin.op, l, r);
            if made.k != K.tnone || !(bin.op in ["==", "!=", "<", ">", "<=", ">=", "in", "&&", "||"]) { return made }
        }
        if (l.k != K.tnone && r.k != K.tnone) { return types.binary_result(bin.op, l, r); };
    } else if (arg.k == K.rec) {
        let rec = arg as RecLit;
        let fields: [Field] = [];
        for i in 0..len(rec.keys) {
            let ft = self(st, ts, before, rec.vals[i], depth + 1);
            if (rec.keys[i] == "..." || ft.k == K.tnone) { return { k: K.tnone }; };
            fields += { name: rec.keys[i], opt: false, typ: ft };
        };
        return { k: K.trec, fields: fields };
    } else if (arg.k == K.index) {
        let base = self(st, ts, before, (arg as Index).arr, depth + 1);
        if (base.k == K.tarr || base.k == K.tarrfix) { return types.arr_elem_of(base); };
        if (base.k == K.tstr) { return { k: K.tbyte }; };
    } else if (arg.k == K.dot) {
        let dot = arg as Dot;
        let base = self(st, ts, before, dot.obj, depth + 1);
        if (base.k == K.trec) { return types.member_field_type(base, dot.key); };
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
            if dot.key == "map" && len(c.args) == 1 {
                let base = self(st, ts, before, dot.obj, depth + 1);
                let elem = types.arr_elem_of(base);
                if elem.k != K.tunk {
                    let rt = gen_map_result(st, ts, before, c.args[0], elem, depth + 1);
                    if rt.k != K.tnone { return { k: K.tarr, of: rt } }
                }
            }
            if dot.key in ["filter", "sorted", "sort"] {
                let base = self(st, ts, before, dot.obj, depth + 1);
                return dot.key == "filter" ? types.filter_result(base) : base
            }
        }
        if (c.callee.k == K.id && (c.callee as Leaf).v == "some" && len(c.args) == 1) {
            return { k: K.topt, of: self(st, ts, before, c.args[0], depth + 1) };
        };
        if (c.callee.k == K.id) {
            let name = (c.callee as Leaf).v;
            if name == "range" { return { k: K.tarr, of: { k: K.tlong } } }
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
        for local in st.locals { if name == local.name { return local.typ } }
        let braces = 0;
        let i = before - 1;
        while (i > 0) {
            if (is_punct(ts, i, "}")) { braces++; }
            else if (is_punct(ts, i, "{") && braces > 0) { braces--; }
            else if (braces == 0 && ts[i].t == K.id && ts[i].v == name && import_file(ts[i].line) == import_file(arg.line)) {
                let decl = ts[i - 1].v == "let" || ts[i - 1].v == "const";
                if (is_punct(ts, i + 1, ":") && (decl || (ts[i - 1].v == "(" || ts[i - 1].v == ",") && gen_param_seen(ts, i, before))) {
                    let at = i + 2;
                    if is_op(ts, at + 1, "<") && gen_lookup(st, gen_scope(st.env, ts[i]), ts[at].v) >= 0 {
                        let end = gen_args(st, ts, at + 1, len(ts) - 1);
                        let alias: [Tok] = [];
                        gen_expand(st, ts, at, end.pos, "", depth + 1, false, alias);
                        alias += ts[len(ts) - 1];
                        return parse_type_full(alias, 0).node
                    }
                    return parse_type_full(ts, at).node;
                };
                if (decl && is_op(ts, i + 1, "=")) {
                    return self(st, ts, i - 1, parse_expr(ts, i + 2).node, depth + 1);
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
    } else if (got.k == want.k && (got.k == K.tarr || got.k == K.tset || got.k == K.topt)) {
        self(st, d, (got as TOf).of, (want as TOf).of, found, at);
    } else if (got.k == K.tmap && want.k == K.tmap) {
        self(st, d, (got as TMap).key, (want as TMap).key, found, at);
        self(st, d, (got as TMap).of, (want as TMap).of, found, at);
    };
};

def gen_inferred(st: GenState, d: GenTemplate, ts: [Tok], start: long, open: long, reference: Type) -> GenArgs {
    let found: [str] = [];
    for i in 0..len(d.params) { found += ""; };
    let actual: ParsedArgs = { args: [], names: [], sites: [], pos: open };
    let inputs: [Type] = [];
    if reference.k == K.tfunc { inputs = (reference as TFunc).args }
    else {
        actual = parse_args(ts, open + 1);
        for arg in actual.args { inputs += gen_actual(st, ts, start, arg, 0) }
    }
    // A template's own T must not resolve to an enclosing caller's T.
    let saved = gen_bindings;
    gen_bindings = [];
    let pos = 1;
    for i in 0..len(inputs) {
        if (i < len(actual.names) && actual.names[i] != "") {
            pos = 1;
            while (pos + 2 < len(d.body) && is_punct(d.body, pos + 1, ":") && d.body[pos].v != actual.names[i]) {
                pos = parse_type_full(d.body, pos + 2).pos + 1;
            };
            if (pos + 2 >= len(d.body) || !is_punct(d.body, pos + 1, ":")) { break; };
        };
        if (pos + 2 >= len(d.body) || !is_punct(d.body, pos + 1, ":")) { break; };
        let formal = parse_type_full(d.body, pos + 2);
        let at = ts[start];
        if i < len(actual.args) { at = { ...at, line: actual.args[i].line, col: actual.args[i].col } }
        gen_constrain(st, d, inputs[i], formal.node, found, at);
        pos = formal.pos + 1;
    };
    gen_bindings = saved;
    let args: [[Tok]] = [];
    for i in 0..len(found) {
        if (found[i] == "") {
            gen_error(st, ts[start], "missing type argument '" + d.params[i] + "' for '" + d.name + "' (cannot infer from arguments)");
            break;
        };
        if found[i].contains("$") {
            args += [[{ ...ts[start], t: K.id, v: found[i] }]];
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
        if (implicit && (d.kind != "def" || check_only || (p > 0 && ts[p - 1].v == "def"))) { out += t; p++; continue; };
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
        if (i >= 2 && (ts[i - 2].v == "type" || ts[i - 2].v == "def" || ts[i - 2].v == "new" || ts[i - 2].v == ":")) { user = true; };
        if (nm == "Result" || nm == "Ok" || nm == "Err") { result = true; };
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

export { specialize, gen_named_type, GenLibrary, GenericEnv };
