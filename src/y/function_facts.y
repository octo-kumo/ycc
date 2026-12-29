// Bindings are replayed through the checker, never appended behind the
// name index's back. A type carrying declaration identity, inference state
// or a live recursive reference must instead be rebuilt by the checker.
def fn_portable(t: Type) -> bool {
    if t.k in [K.tpend, K.tinfer, K.terr, K.tref, K.tpack] || types.type_identity(t) != "" { return false }
    if t.k == K.tunk { return !types.has_free(t) }
    return !type_any_child(t, (child: Type) => !fn_portable(child))
}

def fn_read_type(c: FunctionCache, cur: Cursor) -> Type {
    let wire = pack_get(cur);
    if let some(t) = c.leaf_types[wire] { return t }
    let t = tdecode(wire);
    if len(wire) == 1 { c.leaf_types[wire] = t }
    t
}

def fn_restore_types(s: FnScan, st: TcSt, row: str) -> TcSt {
    let cur = { s: row, p: 0 };
    for n in s.nodes {
        let id = n.eid;
        st.cu.expr_type[id] = fn_read_type(s.cache, cur);
        let flags = pack_num(cur);
        st.cu.expr_alloc[id] = (flags & 1) != 0;
        st.cu.expr_ctx[id] = flags >> 1;
        if n.k == K.func { st.cu.inferred_ret[id] = fn_read_type(s.cache, cur) }
    }
    let depth = st.fdepth;
    while cur.p < len(row) {
        let name = s.names[pack_num(cur)];
        let typ = fn_read_type(s.cache, cur);
        let kind = pack_get(cur);
        let fd = pack_num(cur);
        let line = s.line + ((pack_get(cur) to long) ?? 0);
        st = types.st_bind({ ...st, fdepth: fd }, name, typ, kind, line, pack_num(cur))
    }
    { ...st, fdepth: depth }
}

def fn_save_types(s: FnScan, st: TcSt, first: long, key: str, d: Decl) -> void {
    let fields: [str] = [];
    let cu = st.cu;
    for n in s.nodes {
        let id = n.eid;
        let t = cu.expr_type[id];
        if !fn_portable(t) || cu.method_target[id] != "" || cu.json_shape[id] >= 0 ||
            id in cu.catch_types || id in cu.inline_results || id in cu.group_scratch { return }
        pack_put(fields, tcode(t));
        pack_put(fields, ((cu.expr_ctx[id] << 1) | (cu.expr_alloc[id] ? 1 : 0)) as str);
        if n.k == K.func {
            let ret = cu.inferred_ret[id];
            if !fn_portable(ret) { return }
            pack_put(fields, tcode(ret))
        }
    }
    let index: {str => long} = {};
    for i, name in s.names { index[name] = i }
    for i in first..len(st.bindings) {
        let b = st.bindings[i];
        if !(b.name in index) { return }
        // The one temporary pending binding is shadowed by the checked
        // signature before the next declaration can observe it.
        let t = b.name == d.name ? cu.expr_type[d.v.eid] : b.typ;
        if !fn_portable(t) { return }
        pack_put(fields, index[b.name]! as str);
        pack_put(fields, tcode(t));
        pack_put(fields, b.kind);
        pack_put(fields, b.fdepth as str);
        pack_put(fields, (b.line - s.line) as str);
        pack_put(fields, b.col as str)
    }
    s.cache.rows[key] = join(fields, "")
}

// A fact-only replay is legal only if checking left the original tree intact.
// In particular never replay a method selection, contextual rewrite, ownership
// transformation or inference side effect as if it were just a result type.
def fn_check(c: FunctionCache, st: TcSt, d: Decl) -> TcSt {
    let s = fn_scan(c, st.cu, d, false);
    let syntax = pkg.pk_hash_text(s.h);
    for name in s.names {
        if name == d.name || name in c.local { continue }
        if argbind.overloaded(name) || name == "region$" { s.portable = false; break }
        let b = types.lookup(st.bindings, name);
        if b.kind == "local" { s.portable = false; break }
        pkg.pk_hash_str(s.h, b.kind);
        fn_type_key(s, b.typ);
        if let some(value) = types.tc_constants[name] { pkg.pk_hash_str(s.h, value as str) }
    }
    if !s.portable || s.nested || s.nodes.some(n => n.k in [K.dot, K.dotassign, K.trycatch, K.convert, K.err]) {
        c.types.total++;
        return types.typeof_expr(st, d).st
    }
    let key = "t" + pkg.pk_hash_text(s.h);
    if let some(row) = fn_query(c, key, c.types) { return fn_restore_types(s, st, row) }
    let first = len(st.bindings);
    let before = st.cu.max_eid;
    let promises = len(st.cu.promises);
    let kernels = len(st.kernels);
    let escaped = len(types.escaped());
    st = types.typeof_expr(st, d).st;
    if len(st.errors) || len(st.lower) || st.cu.max_eid != before || len(st.cu.promises) != promises ||
        len(st.kernels) != kernels || len(types.escaped()) != escaped || st.cu.saw_view_cases { return st }
    let after = fn_scan(c, st.cu, d, false);
    if pkg.pk_hash_text(after.h) == syntax && len(after.nodes) == len(s.nodes) &&
        after.nodes.all((n, i) => n.eid == s.nodes[i].eid) { fn_save_types(s, st, first, key, d) }
    st
}

// Escape analysis runs in callee-first SCC order. Fingerprint the summaries
// actually visible on this iteration, not the bodies of other definitions.
// Replaying loop sites preserves the later automatic region placement pass.
def fn_escape(c: FunctionCache, cu: CheckedUnit, d: EDef, first: bool, loops: [Node], owners: [str]) -> Fx {
    let s = fn_typed(c, cu, d.func, d.name);
    if s.captured {
        c.escape.total++;
        return escape.fx_of_def(d, first)
    }
    pkg.pk_mix(s.h, first ? 1 : 0);
    for name in s.names { pkg.pk_hash_str(s.h, escape.esc_export(name == "self" ? d.name : name)) }
    let key = "e" + pkg.pk_hash_text(s.h);
    if let some(row) = fn_query(c, key, c.escape) {
        let cur = { s: row, p: 0 };
        let ps = split(pack_get(cur), "\t");
        if len(ps) == 5 { ps += "" }
        while cur.p < len(row) {
            loops += s.nodes[pack_num(cur)];
            owners += pack_num(cur) == 1 ? d.name : ""
        }
        return escape.fx_fields(ps)
    }
    let start = len(loops);
    let result = escape.fx_of_def(d, first);
    let fields: [str] = [];
    pack_put(fields, escape.fx_encode(result));
    for i in start..len(loops) {
        let j = 0;
        while j < len(s.nodes) && s.nodes[j] != loops[i] { j++ }
        if j == len(s.nodes) { return result }
        pack_put(fields, j as str);
        pack_put(fields, owners[i] == "" ? "0" : "1")
    }
    c.rows[key] = join(fields, "");
    result
}

// Store local lifetime transfer sites, not a conclusion about the entire
// program. The current caller graph still supplies callback arguments,
// recursive edges, propagated effects, promise checks and diagnostic paths.
def fn_life(c: FunctionCache, st: LifeSt, d: Decl) -> void {
    let f = d.v as Func;
    let s = fn_typed(c, st.cu, f, d.name);
    let ft = facts.checked_type(st.cu, f);
    if s.nested || s.captured || facts.checked_alloc(st.cu, d) ||
        (ft.k == K.tfunc && types.unfold((ft as TFunc).ret).k == K.tfunc) ||
        s.names.some(name => name in st.aliases) {
        c.life.total++;
        lifetime.life_walk(st, d);
        return
    }
    for name in s.names {
        pkg.pk_mix(s.h, name in st.mut_globals ? 1 : 0);
        let i = parser.nameix_get(st.ix, name);
        let calls = i > 0 && i <= st.imports ? st.fns[i].bits & (lifetime.L_CALLS | lifetime.L_EACH) : 0;
        pkg.pk_mix(s.h, calls)
    }
    let key = "l" + pkg.pk_hash_text(s.h);
    if let some(row) = fn_query(c, key, c.life) {
        let fi = lifetime.life_fn(st, f, d.name, false);
        let cur = { s: row, p: 0 };
        for i in 0..pack_num(cur) {
            let call = s.nodes[pack_num(cur)] as Call;
            let name = (call.callee as Leaf).v;
            st.calls += { name: name == "self" ? d.name : name, call }
        }
        for id in pack_get_strs(cur) { st.values += c.spelling[id] ?? id }
        for id in pack_get_strs(cur) { st.given += c.spelling[id] ?? id }
        while cur.p < len(row) {
            let id = pack_get(cur);
            let bits = pack_num(cur);
            let flags = pack_num(cur);
            let cb = pack_num(cur);
            let line = s.line + ((pack_get(cur) to long) ?? 0);
            let col = pack_num(cur);
            let what = pack_get(cur);
            st.uses += { from: fi, name: c.spelling[id] ?? id, bits, repeat: (flags & 1) != 0,
                region: (flags & 2) != 0, heap: (flags & 4) != 0, process: (flags & 8) != 0,
                cb_eff: cb, line, col, what, seen: pack_num(cur) }
        }
        return
    }
    let calls = len(st.calls);
    let values = len(st.values);
    let given = len(st.given);
    let uses = len(st.uses);
    let aliases = len(st.aliases);
    let fn_count = len(st.fns);
    lifetime.life_walk(st, d);
    if len(st.aliases) != aliases || len(st.fns) != fn_count + 1 { return }
    let fields: [str] = [];
    pack_put(fields, (len(st.calls) - calls) as str);
    if len(st.calls) != calls {
        let index: {long => long} = {};
        for j, node in s.nodes { if node.k == K.call { index[node.eid] = j } }
        for i in calls..len(st.calls) {
            let id = st.calls[i].call.eid;
            if !id || !(id in index) { return }
            pack_put(fields, index[id]! as str)
        }
    }
    pack_put(fields, (len(st.values) - values) as str);
    for i in values..len(st.values) { pack_put(fields, c.symbols[st.values[i]] ?? st.values[i]) }
    pack_put(fields, (len(st.given) - given) as str);
    for i in given..len(st.given) { pack_put(fields, c.symbols[st.given[i]] ?? st.given[i]) }
    for i in uses..len(st.uses) {
        let u = st.uses[i];
        if u.from != fn_count { return }
        let flags = (u.repeat ? 1 : 0) | (u.region ? 2 : 0) | (u.heap ? 4 : 0) | (u.process ? 8 : 0);
        pack_put(fields, c.symbols[u.name] ?? u.name);
        pack_put(fields, u.bits as str);
        pack_put(fields, flags as str);
        pack_put(fields, u.cb_eff as str);
        pack_put(fields, (u.line - s.line) as str);
        pack_put(fields, u.col as str);
        pack_put(fields, u.what);
        pack_put(fields, u.seen as str)
    }
    c.rows[key] = join(fields, "")
}
