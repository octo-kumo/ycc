import fnshape from "./function_shape.y";

// A query names nodes by structural order. Source positions are relative to
// the declaration so inserts above it don't evict unrelated functions.
type FnScan = {
    cache: FunctionCache, cu: CheckedUnit, h: PkHash, line: long, typed: bool,
    nodes: [Node], names: [str], seen: {str => bool}, refs: {str => Type}, in_shape: bool,
    portable: bool, nested: bool, captured: bool
};

// A type is a graph, not a tree. Hash each declared shape once per unit,
// with its own visited set: a cached child digest must not depend on where
// a previous traversal happened to cut a cycle. Only the stable digest,
// never the object identity used for memoization, enters a persistent key.
def fn_type_key(s: FnScan, t: Type) -> void {
    let h = s.h;
    pkg.pk_mix(h, t.k);
    let identity = "";
    if t.k == K.tref { identity = "#" + (t as TRef).tmp }
    else {
        let d = types.identity_of(t);
        if d.wire_digest != "" {
            // Each exported signature can contain a separate decoded copy
            // of the same large graph. Use its complete, stable encoding
            // instead of repeatedly resolving every nested declaration.
            s.portable = false;
            pkg.pk_mix(h, 0xffffffff);
            pkg.pk_hash_str(h, d.wire_digest);
            return
        }
        identity = d.name
    }
    if identity != "" {
        s.portable = false;
        pkg.pk_hash_str(h, identity);
        if !s.in_shape {
            let digest = s.cache.shapes[identity];
            if digest == none || digest!.typ != t {
                s.in_shape = true;
                s.refs = {};
                s.h = pkg.pk_hash_new();
                self(s, t);
                digest = some({ typ: t, hash: s.h });
                s.cache.shapes[identity] = digest!;
                s.h = h;
                s.in_shape = false
            }
            pkg.pk_mix(h, digest!.hash.a);
            pkg.pk_mix(h, digest!.hash.b);
            return
        }
        if let some(prev) = s.refs[identity] {
            if t.k == K.tref || prev == t { return }
        }
        s.refs[identity] = t
    } else { pkg.pk_mix(h, 0) }
    if t.k == K.tref {
        let r = t as TRef;
        pkg.pk_hash_str(h, r.name);
        self(s, r.to);
        return
    }
    if t.k == K.tpend || t.k == K.terr || t.k == K.tinfer {
        s.portable = false;
        return
    }
    if t.k == K.tunk && types.has_free(t) { s.portable = false; pkg.pk_mix(h, 1) }
    if t.k == K.trec || t.k == K.tpack {
        let fields = t.k == K.trec ? (t as TRec).fields : (t as TPack).fields;
        if t.k == K.tpack { pkg.pk_mix(h, (t as TPack).bk) }
        pkg.pk_mix(h, len(fields));
        for f in fields {
            pkg.pk_hash_str(h, f.name);
            pkg.pk_mix(h, f.opt ? 1 : 0);
            pkg.pk_hash_str(h, f.init ?? "");
            self(s, f.typ)
        }
        return
    }
    if t.k == K.tfunc {
        let f = t as TFunc;
        pkg.pk_mix(h, f.eff);
        pkg.pk_mix(h, len(f.args));
        for arg in f.args { self(s, arg) }
        self(s, f.ret)
    } else if t.k == K.tmap {
        self(s, (t as TMap).key);
        self(s, (t as TMap).of)
    } else if t.k == K.tarr || t.k == K.tset || t.k == K.topt { self(s, (t as TOf).of) }
    else if t.k == K.tarrfix || t.k == K.tview {
        pkg.pk_mix(h, (t as TFix).n);
        self(s, (t as TFix).of)
    } else if t.k == K.tptr || t.k == K.tmmio { self(s, (t as TPtr).to) }
    else if t.k == K.tunion || t.k == K.tparams {
        let ts = (t as TList).ts;
        pkg.pk_mix(h, len(ts));
        for member in ts { self(s, member) }
    } else if t.k == K.tint {
        let v = t as TInt;
        pkg.pk_mix(h, (v.w << 2) | (v.sg ? 2 : 0) | (v.be ? 1 : 0))
    } else if t.k == K.tname { pkg.pk_hash_str(h, (t as TName).name) }
    else if t.k == K.tpat { pkg.pk_hash_str(h, tcode(t)) }
}

def fn_name_key(s: FnScan, name: str) -> void {
    pkg.pk_hash_str(s.h, s.cache.symbols[name] ?? name);
    if name == "" || name in s.seen { return }
    s.seen[name] = true;
    s.names += name;
    if s.typed {
        let captured = escape.esc_captured(name);
        s.captured = s.captured || captured;
        pkg.pk_mix(s.h, captured ? 1 : 0);
        pkg.pk_mix(s.h, escape.esc_rebound(name) ? 1 : 0);
        pkg.pk_mix(s.h, name in s.cu.scalar_arrays ? 1 : 0);
        pkg.pk_hash_str(s.h, types.bind_kind(name));
        if let some(t) = s.cu.fn_types[name] { fn_type_key(s, t) }
    }
}

def fn_node_key(s: FnScan, n: Node) -> void {
    let h = s.h;
    pkg.pk_mix(h, n.k);
    pkg.pk_mix(h, n.line == 0 ? 0 : n.line - s.line + 2147483648);
    pkg.pk_mix(h, n.col);
    if n.k == K.func && len(s.nodes) > (s.typed ? 0 : 1) { s.nested = true }
    s.nodes += n;
    if s.typed {
        let cu = s.cu;
        let id = n.eid;
        fn_type_key(s, facts.checked_type(cu, n));
        if n.k == K.func { fn_type_key(s, facts.checked_ret(cu, n as Func)) }
        if let some(target) = cu.method_target[id] { fn_name_key(s, target) }
        if let some(t) = cu.catch_types[id] { fn_type_key(s, t) }
        let flags = (facts.flags_at(cu, id) & 1) | (id in cu.local_options ? 2 : 0) |
            (id in cu.inline_results ? 4 : 0) | (id in cu.group_scratch ? 8 : 0) |
            (escape.direct_option(n) ? 16 : 0) | (id == 0 ? 32 : 0);
        pkg.pk_mix(h, flags);
        pkg.pk_mix(h, facts.checked_ctx(cu, n));
    }
    fn_shape(s, n)
}

def fn_scan(c: FunctionCache, cu: CheckedUnit, node: Node, typed: bool) -> FnScan {
    let s: FnScan = { cache: c, cu, h: pkg.pk_hash_new(), line: node.line, typed,
        nodes: [], names: [], seen: {}, refs: {}, in_shape: false, portable: true, nested: false, captured: false };
    fn_node_key(s, node);
    s
}

// SCC iterations, lifetime and emission share the same checked tree. Fork
// only the hash state; each consumer adds its own external dependencies.
def fn_typed(c: FunctionCache, cu: CheckedUnit, f: Func, name: str) -> FnScan {
    if let some(tree) = c.typed[f.eid] {
        if (tree.nodes[0] as Func) == f {
            return { cache: c, cu, h: { ...tree.hash }, line: f.line, typed: true,
                nodes: tree.nodes, names: tree.names, seen: {}, refs: {}, in_shape: false,
                portable: false, nested: tree.nested, captured: tree.captured }
        }
    }
    let s = fn_scan(c, cu, f, true);
    fn_name_key(s, name);
    if f.eid != 0 {
        c.typed[f.eid] = { hash: { ...s.h }, nodes: s.nodes, names: s.names, nested: s.nested, captured: s.captured }
    }
    s
}

// Placement changes only the blocks in the undo log and the local arrays
// split into scalar slots. A full ownership rewrite drops every scan instead.
def fn_after_regions(c: FunctionCache, cu: CheckedUnit) -> void {
    if !len(c.typed) || (c.epoch == cu.max_eid && c.slots == len(cu.scalar_arrays)) { return }
    let changed = escape.esc_edits();
    let slots = c.slots != len(cu.scalar_arrays);
    c.epoch = cu.max_eid;
    c.slots = len(cu.scalar_arrays);
    if !len(changed) && !slots { return }
    let stale: [long] = [];
    for id, tree in c.typed {
        if (slots && tree.names.some(name => name in cu.scalar_arrays)) ||
            (len(changed) && tree.nodes.some(n => n.k == K.block && n.eid in changed)) { stale += id }
    }
    for id in stale { c.typed.remove(id) }
}
