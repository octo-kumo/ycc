// escape.y -- what may outlive a region.

import graph from "./scc.y";
import tags from "./tags.y";
import facts from "./checked.y";
import types from "./types.y";
import parser from "./parser.y";

const E_FRESH = 1;   // made here: in the region, or by the def being summarised
const E_GLOB = 2;    // from outside: a global, a capture, an argument of a region's def
const E_HEAP = 4;    // made inside a `heap { .. }`: the collector's, kept
const E_PARAMS = 4294967288;   // bits 3..31

// A def's summary (see the header). `why` says what makes `g` true, for the
// diagnostic that names the call.
type Fx = { g: bool, p: long, r: long, a: bool, cp: long, why: str };
// A def to summarise: its name, its function, its summary's index.
type EDef = { name: str, func: Func, fx: long };
type ESt = { mode: long, ix: NameIx, vs: [long], vc: [long], rd: [bool], again: bool, heap: long, lit: long, me: str, allp: long, fresh_write: bool,
    g: bool, p: long, r: long, a: bool, cp: long, why: str, esc: bool, explicit: bool, errs: [Diag], pl: [bool], anon: long, rec: bool, try_ev: [long],
    cells: {str => long}, pooled: bool };

// The summaries by name: the defs of this unit and the externs it calls.
let ex_cu = facts.checked_empty();
let ex_ix: NameIx = parser.nameix_new(2);
let ex_fx: [Fx] = [];
let ex_defs: [EDef] = [];
// Set for the run over a program own.y rewrote (esc_owned).
let ex_lends: {long => bool} = {};
let ex_lent: {long => bool} = {};
// The loops wrapped this run.
let ex_wrapped = 0;
let ex_rounds = 0;
// Whether the unit has a `region { .. }` at all (the checker notes it), so a
// unit with none skips the walk that looks for them.
let ex_has_region = false;
// The loops es_loop kept, and the def each is in.
let ex_loops: [Node] = [];
let ex_lme: [str] = [];
// Definition owning a summary (-1 for an extern).
let ex_dof: [long] = [];
// The bindings some closure keeps: each lives in a cell of its own, made anew
// whenever the binding is.
let ex_caps: {str => bool} = {};
// A new binding may cease to denote its initializer, even across a loop
// back edge or a write through a closure. Names are unique after renaming.
let ex_rebound: {str => bool} = {};

def pbit(i: long) -> long {
    if (i < 14) { 8 << i } else { E_GLOB }
};

// What parameter i reaches (its elements, its fields), apart from the value
// itself: so a def that writes into an array it was given's elements is told
// from one that grows the array.
def pcbit(i: long) -> long {
    if (i < 14) { 131072 << i } else { E_GLOB }
};

def ev0() -> long { 0 };

def evp(s: long, c: long) -> long { (s & 4294967295) | (c << 32) };

def evs(v: long) -> long { v & 4294967295 };

def evc(v: long) -> long { v >>> 32 };

def fx_new() -> Fx { { g: false, p: 0, r: 0, a: false, cp: 0, why: "" } };

// A transfer never recursively solves another definition. Reuse the
// binding table and bit vectors across SCC iterations and definitions.
type EWork = { ix: NameIx, vs: [long], vc: [long], rd: [bool], pl: [bool] };
def es_work() -> EWork {
    { ix: parser.nameix_new(16), vs: [], vc: [], rd: [], pl: [] }
}
let ex_work = es_work();

def es_new(mode: long) -> ESt {
    let w = mode == 0 ? ex_work : es_work();
    if w.ix.n {
        // Don't make every tiny definition clear a huge predecessor's table.
        if len(w.ix.keys) > 1024 { w.ix = parser.nameix_new(16) }
        else {
            for i in 0..len(w.ix.keys) { w.ix.hs[i] = -1; w.ix.keys[i] = "" }
            w.ix.n = 0
        }
        while len(w.vs) {
            let i = len(w.vs) - 1;
            w.vs.remove(i); w.vc.remove(i); w.rd.remove(i); w.pl.remove(i)
        }
    }
    { mode: mode, ix: w.ix, vs: w.vs, vc: w.vc, rd: w.rd, again: false, heap: 0, lit: 0, me: "", allp: 0, fresh_write: false,
        g: false, p: 0, r: 0, a: false, cp: 0, why: "", esc: false, explicit: false, errs: [], pl: w.pl, anon: 0, rec: false, try_ev: [],
        cells: {}, pooled: false }
};

// ── types: only "can a value of this type hold a reference" matters ──────

// A type whose values are plain words: nothing to free, nothing to keep.
def plain(t: Type) -> bool {
    let k = types.unfold(t).k;
    k == K.tlong || k == K.tshape || k == K.tbool || k == K.tbyte || k == K.tf32 || k == K.tfloat || k == K.tvoid || k == K.tint
};

// ── the scope's bindings ─────────────────────────────────────────────────

def es_local(es: ESt, name: str) -> long {
    parser.nameix_get(es.ix, name)
};

// Bind a name of the scope (a `let`, a parameter, a loop variable).
def es_bind(es: ESt, name: str, v: long) -> void {
    if (es_local(es, name) < 0) {
        parser.nameix_put(es.ix, name, len(es.vs));
        es.vs += 0;
        es.vc += 0;
        es.rd += false;
        es.pl += plain(types.bind_type(name));
    };
    es_join(es, name, v);
};

def es_join(es: ESt, name: str, v: long) -> void {
    let i = es_local(es, name);
    if (i >= 0 && !es.pl[i]) {
        let s = es.vs[i] | evs(v);
        let c = es.vc[i] | evc(v);
        if (s != es.vs[i] || c != es.vc[i]) {
            if (es.rd[i]) { es.again = true; };
            es.vs[i] = s;
            es.vc[i] = c;
        };
    };
};

// A name read: a binding of the scope, or something from outside.
def es_name(es: ESt, name: str) -> long {
    let i = es_local(es, name);
    if (i >= 0) {
        if (es.pl[i]) { 0 } else {
            es.rd[i] = true;
            evp(es.vs[i], es.vc[i])
        }
    } else if (name == "none" || plain(types.bind_type(name))) {
        ev0()
    } else {
        evp(E_GLOB, E_GLOB)
    }
};

// What an assignment changes in a place: the name at its root, when it is a
// binding of the scope, now reaches v as well.
def es_root(es: ESt, node: Node, v: long) -> void {
    let n = node;
    let go = true;
    while (go) {
        if (n.k == K.dot) {
            let d = n as Dot;
            n = d.obj;
        } else if (n.k == K.index) {
            let x = n as Index;
            n = x.arr;
        } else if (n.k == K.cast || n.k == K.convert || n.k == K.narrow) {
            let conv = n as Narrow;
            n = conv.e;
        } else if (n.k == K.call) {
            let call = n as Call;
            if (!is_named(call.callee, "unwrap") || len(call.args) != 1) { break; };
            n = call.args[0];
        } else { go = false; };
    };
    if (n.k == K.id) {
        let leaf = n as Leaf;
        es_join(es, leaf.v, evp(0, evs(v) | evc(v)));
    };
};

// ── effects ──────────────────────────────────────────────────────────────

// Whether es_fail will use its message: the first reason a summary gets, and
// every report of an explicit region. A caller that builds a message out of
// names asks first.
def es_want(es: ESt) -> bool {
    if (es.mode == 0) { !es.g } else { es.explicit }
};

def es_fail(es: ESt, msg: str, node: Node) -> void {
    if (es.mode == 0) {
        if (!es.g) { es.why = msg; };
        es.g = true;
    } else {
        es.esc = true;
        if (es.explicit) {
            let n = len(es.errs);
            if (n == 0 || es.errs[n - 1].line != node.line || es.errs[n - 1].col != node.col) {
                es.errs += err_at(msg, node.line, node.col, "Y102");
            };
        };
    };
};

// Memory `obj` comes from takes a reference or grows: an error unless it was
// all made here. No bits is no memory (a summary still being made reads as
// none, and the fixed point comes back to it).
def es_hit(es: ESt, obj: long, node: Node, msg: str) -> void {
    let bits = obj;
    if ((bits & ~E_FRESH) != 0) {
        if (es.mode == 0) {
            if ((bits & (E_GLOB | E_HEAP)) != 0) { es_fail(es, msg, node); };
            es.p = es.p | (bits & E_PARAMS);
        } else {
            es_fail(es, msg, node);
        };
    };
};

// What a value shares that the caller cannot vouch for: made here (a region
// value, or a summarised def's own), or a parameter.
def es_kept(es: ESt, v: long) -> bool {
    let b = evs(v) | evc(v);
    if (es.mode == 0) { (b & (E_FRESH | E_PARAMS)) != 0 } else { (b & E_FRESH) != 0 }
};

// Fresh objects share a provenance bit, so a write through one alias
// must also reach reads through the others, including across a loop edge.
def es_write(es: ESt, obj: long, bits: long) -> void {
    if !es.fresh_write && (obj & bits & E_FRESH) != 0 {
        es.fresh_write = true;
        es.again = true
    }
}

def es_store(es: ESt, obj: long, v: long, node: Node) -> void {
    es_write(es, obj, evs(v) | evc(v));
    if (es_kept(es, v)) {
        es_hit(es, obj, node, if (es.mode == 0) { "stores a reference into memory it was given or a global" } else { "a reference made in this region is stored into memory that outlives it" });
    };
};

// An array or map that grows takes its new block from where allocation goes:
// fine in a `heap { .. }`.
def es_grow(es: ESt, obj: long, node: Node) -> void {
    if (es.heap == 0) {
        es_hit(es, obj, node, if (es.mode == 0) { "grows memory it was given or a global" } else { "this grows a value made outside the region, and the new block would be the region's" });
    };
};

def es_outer(es: ESt, name: str, v: long, node: Node) -> void {
    if (es_kept(es, v)) {
        let msg = "";
        if (es_want(es)) {
            msg = if (es.mode == 0) { "stores into '" + edisp(name) + "', which outlives it" } else { "a reference made in this region escapes to '" + edisp(name) + "', which outlives it" };
        };
        es_fail(es, msg, node);
    };
};

// A fresh value: allocation goes to the region (or the def's caller's), or in
// a `heap { .. }` to the collector.
def es_alloc(es: ESt) -> long {
    if (es.heap > 0) { E_HEAP } else {
        es.a = true;
        E_FRESH
    }
};

// A function value the code calls, or hands to a def that calls it: a literal
// was walked in place, a def of the unit's has a summary, anything else is
// unknown (in a summary: a parameter's bit in `cp`).
def es_fnval(es: ESt, arg: Node, av: long, node: Node) -> void {
    if (arg.k == K.func) {
    } else if (arg.k == K.id && fx_named(es, arg) >= 0) {
        let leaf = arg as Leaf;
        let fi = fx_named(es, arg);
        let f = ex_fx[fi];
        if (f.g || f.p != 0 || f.cp != 0) {
            let msg = "";
            if (es_want(es)) {
                msg = if (es.mode == 0) { "passes '" + edisp(leaf.v) + "' on to be called" } else { "'" + edisp(leaf.v) + "' is called with values the compiler cannot see, and it may keep them" };
            };
            es_fail(es, msg, node);
        };
    } else if ((evs(av) & ~E_FRESH) != 0) {
        if (es.mode == 0) {
            es.cp = es.cp | (evs(av) & E_PARAMS);
            if ((evs(av) & (E_GLOB | E_HEAP)) != 0) { es_fail(es, "calls a function value", node); };
        } else {
            es_fail(es, "a call through a function value inside a region: the compiler cannot see what it keeps", node);
        };
    };
};

// The summary a name not bound in the scope names, or -1.
def fx_named(es: ESt, node: Node) -> long {
    let leaf = node as Leaf;
    if (es_local(es, leaf.v) >= 0) { -1 } else { parser.nameix_get(ex_ix, leaf.v) }
};

// A name as the source spells it (rename's `$N` dropped).
def edisp(name: str) -> str {
    let i = index_of(name, "$");
    if (i < 0) { name } else { name[0:i] }
};

// A loop the summary walk passes, kept as a candidate for an automatic region
// (auto_loop): once per def, and not from a named def walked inside another
// (that one is summarised, and its loops kept, on its own).
def es_loop(es: ESt, loop: Node) -> void {
    if (es.mode == 0 && es.rec && es.lit == es.anon) {
        if es.pooled {
            let site: Node = { k: K.void, eid: loop.eid, line: loop.line, col: loop.col };
            ex_loops += site
        } else { ex_loops += loop }
        ex_lme += es.lit == 0 ? es.me : "";
    };
};

// ── the walk ─────────────────────────────────────────────────────────────


def ev_list(es: ESt, xs: [Node]) -> [long] {
    let out: [long] = [];
    let i = 0;
    while (i < len(xs)) {
        out += ev(es, xs[i]);
        i++;
    };
    out
};

// Mutations take effect in source order. Effect summaries, however, refer
// to parameter indices, so keep each abstract value in its bound slot.
def ev_arguments(es: ESt, call: Call) -> [long] {
    if (len(call.order) == 0) { return ev_list(es, call.args); };
    let out: [long] = [];
    for i in 0..len(call.args) { out += 0; };
    foreach (slot in call.order) { out[slot] = ev(es, call.args[slot]); };
    out
};

def ev_all(avs: [long]) -> long {
    let b = 0;
    let i = 0;
    while (i < len(avs)) {
        b = b | evs(avs[i]) | evc(avs[i]);
        i++;
    };
    b
};

// A function literal (or a nested def) walked where it is written: its
// parameters may be given anything.
def ev_lit(es: ESt, func: Func, anon: bool) -> void {
    let any = E_FRESH | E_GLOB | es.allp;
    let ps = func.params;
    let i = 0;
    while (i < len(ps)) {
        es_cell(es, ps[i]);
        es_bind(es, ps[i], evp(any, any));
        i++;
    };
    es.lit = es.lit + 1;
    if (anon) { es.anon = es.anon + 1; };
    ev(es, func.body);
    if (anon) { es.anon = es.anon - 1; };
    es.lit = es.lit - 1;
};

def ev(es: ESt, node: Node) -> long {
    let v = ev_node(es, node);
    if es.fresh_write && (evs(v) & E_FRESH) != 0 {
        v = v | evp(0, E_FRESH)
    }
    if (facts.checked_alloc(ex_cu, node)) { evp(es_alloc(es), evs(v) | evc(v)) } else { v }
};

// Explicit return and the error branch of try both transfer the original
// value, including its reachable memory, across every enclosing region.
def ev_return(es: ESt, node: Node, v: long) -> void {
    if (es.lit == 0) {
        if (es.mode == 0) {
            es.r = es.r | v;
        } else if (((evs(v) | evc(v)) & E_FRESH) != 0) {
            es_fail(es, "a reference made in this region is returned out of it", node);
        };
    };
};

// The payload, independent of a checked conversion's option box.
def cast_alloc(dst: Type, src: Type) -> bool {
    if (dst.k == K.tstr) { return types.output_alloc("print", src); };
    if (dst.k == K.tbigint) { return src.k != K.tbigint && src.k != K.tunion; };
    // A union holds a record or another union's member as it is, and boxes the rest.
    if dst.k == K.tunion { return src.k == K.tunk || types.is_boxable_type(src) }
    if dst.k == K.trec { return src.k == K.tunk }
    false
};

// The lifetime and heap reports pass their own CheckedUnit so they do not
// depend on escape.y's module-level ex_cu.
def conversion_alloc(cu: CheckedUnit, n: Narrow) -> bool {
    if (n.k == K.convert) { return true; };
    let dst = types.unfold(n.typ);
    if (plain(dst)) { return false; };
    cast_alloc(dst, types.unfold(facts.checked_type(cu, n.e)))
};

def ev_conversion(es: ESt, n: Narrow) -> long {
    let v = ev(es, n.e);
    if (plain(n.typ)) {
        // Unwrapping a checked scalar cannot retain its box or input.
        if (n.k == K.convert) { return evp(es_alloc(es), 0); };
        return ev0();
    };
    let src = types.unfold(facts.checked_type(ex_cu, n.e));
    let dst = types.unfold(n.typ);
    let fresh = if (cast_alloc(dst, src)) { es_alloc(es) } else { 0 };
    // Formatting and numeric promotion produce independent values. A
    // union projection can instead alias either the box or its contents.
    if ((dst.k == K.tstr || dst.k == K.tbigint) && src.k != dst.k && src.k != K.tunion && src.k != K.tunk) {
        v = ev0();
    } else if (src.k == K.tunion || src.k == K.tunk) {
        let reach = evs(v) | evc(v);
        v = evp(reach, reach);
    };
    if (n.k == K.convert) { return evp(es_alloc(es), fresh | evs(v) | evc(v)); };
    if (dst.k == K.tunion) { return evp(fresh | evs(v), evs(v) | evc(v)); };
    evp(fresh | evs(v), evc(v))
};

def ev_node(es: ESt, node: Node) -> long {
    // a loop body that already failed is no candidate: nothing more to learn
    if (es.esc && !es.explicit) { return 0; };
    let k = node.k;
    if (k == K.num || k == K.char || k == K.bool || k == K.str || k == K.void || k == K.kw_break || k == K.kw_continue || k == K.typedef || k == K.err) {
        ev0()
    } else if (k == K.bstr || k == K.bignum) {
        evp(es_alloc(es), 0)
    } else if (k == K.id) {
        let leaf = node as Leaf;
        let n = leaf.v;
        if (es_local(es, n) < 0 && parser.nameix_get(ex_ix, n) >= 0) {
            // a def as a value: whoever calls it, with whatever
            es_fnval(es, node, evp(E_GLOB, 0), node);
            evp(es_alloc(es), 0)
        } else { es_name(es, n) }
    } else if (k == K.array) {
        let a = node as ArrLit;
        let b = ev_all(ev_list(es, a.elems));
        evp(es_alloc(es), b)
    } else if (k == K.arrrep) {
        let a = node as ArrRep;
        let v = ev(es, a.v);
        evp(es_alloc(es), evs(v) | evc(v))
    } else if types.is_unit_lit(ex_cu, node) { ev0()
    } else if (k == K.setlit) {
        let s = node as ArrLit;
        let b = ev_all(ev_list(es, s.elems));
        evp(es_alloc(es), b)
    } else if (k == K.rec || k == K.map) {
        let r = node as RecLit;
        let b = ev_all(ev_list(es, r.vals));
        if node.eid in ex_cu.inline_results { evp(0, b) } else { evp(es_alloc(es), b) }
    } else if (k == K.bin) {
        let b = node as Bin;
        let op = b.op;
        let l = ev(es, b.l);
        let r = ev(es, b.r);
        let lb = types.unfold(facts.checked_type(ex_cu, b.l)).k == K.tbigint;
        let rb = types.unfold(facts.checked_type(ex_cu, b.r)).k == K.tbigint;
        if (lb != rb) { es_alloc(es); };
        if (op == "in" && types.unfold(facts.checked_type(ex_cu, b.r)).k == K.tstr) { es_alloc(es); };
        if ((op == "|" || op == "&" || op == "-") && types.unfold(facts.checked_type(ex_cu, b.l)).k == K.tset) { es_alloc(es); };
        let tk = types.unfold(facts.checked_type(ex_cu, node)).k;
        if (op == "==" || op == "!=" || op == "<" || op == ">" || op == "<=" || op == ">=" || op == "&&" || op == "||" || op == "in") {
            ev0()
        } else if (tk == K.tptr && (op == "+" || op == "-")) {
            // Offsetting an address preserves its owner without allocating.
            l | r
        } else if (op == "-" && types.unfold(facts.checked_type(ex_cu, b.l)).k == K.tptr) {
            ev0()
        } else if (tk != K.tstr && tk != K.tarr && (evs(l) | evc(l) | evs(r) | evc(r)) == 0 && b.l.k != K.str && b.r.k != K.str) {
            ev0()
        } else if (tk == K.tstr) {
            // a string `+` copies the bytes
            evp(es_alloc(es), 0)
        } else {
            evp(es_alloc(es), evs(l) | evc(l) | evs(r) | evc(r))
        }
    } else if (k == K.trycatch) {
        let tc = node as TryCatch;
        // An expression catch handles the outer Result only. Any nested
        // propagating try still targets the surrounding block or function.
        if tc.block { es.try_ev += 0; }
        let b = ev(es, tc.body);
        let caught = tc.block ? (es.try_ev.pop() ?? 0) : evp(evc(b), evc(b));
        if (len(tc.name) > 0) { es_bind(es, tc.name, caught); };
        let h = ev(es, tc.handler);
        b | h
    } else if (k == K.un) {
        let u = node as Un;
        let v = ev(es, u.e);
        if (u.op == "try") {
            if (len(es.try_ev) > 0) {
                let ti = len(es.try_ev) - 1;
                es.try_ev[ti] = es.try_ev[ti] | v;
            } else {
                ev_return(es, node, v);
            };
            if (plain(facts.checked_type(ex_cu, node))) { ev0() } else { evp(evc(v), evc(v)) }
        } else if (u.op == "defer" || u.op == "!" || (evs(v) | evc(v)) == 0) { ev0() } else { evp(es_alloc(es), 0) }
    } else if (k == K.addr) {
        let w = node as Wrap;
        let v = ev(es, w.e);
        evp(E_FRESH | E_GLOB | evs(v) | evc(v), evc(v))
    } else if (k == K.deref) {
        let w = node as Wrap;
        // An address can refer to a local whose value changed after the
        // address was taken. A reference read through it can be fresh.
        let ptr = ev(es, w.e);
        let reach = E_GLOB | evs(ptr) | evc(ptr);
        if plain(facts.checked_type(ex_cu, node)) { ev0() } else { evp(reach, reach) }
    } else if (k == K.dot) {
        let d = node as Dot;
        let o = ev(es, d.obj);
        if (plain(facts.checked_type(ex_cu, node))) { ev0() } else if (d.key == "ptr") { evp(evs(o) | evc(o), evc(o)) } else { evp(evc(o), evc(o)) }
    } else if (k == K.index) {
        let x = node as Index;
        let a = ev(es, x.arr);
        ev(es, x.idx);
        let at = types.unfold(facts.checked_type(ex_cu, x.arr));
        if at.k == K.tmap && (direct_option(node) || node.eid in ex_cu.local_options) { return evp(evc(a), evc(a)) }
        if at.k == K.tmap {
            // a read `m[k]` boxes the entry and keeps the box in the map
            // (native.y gen_map_get "opt"): a store into the map
            if (es_alloc(es) == E_FRESH) {
                es_hit(es, evs(a), node, if (es.mode == 0) { "keeps a map read's box in a map it was given or a global" } else { "this map read keeps a box of the entry in a map made outside the region (read it with '!' or test it with is_some)" });
            };
        };
        if (at.k == K.tmap) { evp(es_alloc(es) | evc(a), evc(a)) } else if (plain(facts.checked_type(ex_cu, node))) { ev0() } else { evp(evc(a), evc(a)) }
    } else if (k == K.slice) {
        let x = node as Slice;
        // always a new array or string (native.y gen_slice)
        let a = ev(es, x.arr);
        ev(es, x.lo);
        ev(es, x.hi);
        // A copied scalar buffer has no reachable references, even if
        // the source was read through a record containing other scratch.
        let t = types.unfold(facts.checked_type(ex_cu, node));
        let flat = t.k == K.tstr || (t.k == K.tarr && plain((t as TOf).of));
        evp(es_alloc(es), flat ? 0 : evc(a))
    } else if (k == K.call) {
        let call = node as Call;
        ev_call(es, call)
    } else if (k == K.func) {
        let func = node as Func;
        let cap_p = es_cap_prov(es, func);
        ev_lit(es, func, true);
        evp(es_alloc(es) | cap_p, cap_p)
    } else if (k == K.decl) {
        let d = node as Decl;
        if d.v.k == K.array && d.name in ex_cu.scalar_arrays {
            for e in (d.v as ArrLit).elems { ev(es, e) }
            es_bind(es, d.name, ev0())
        } else if (d.v.k == K.func) {
            let func = d.v as Func;
            es_bind(es, d.name, evp(E_FRESH, 0));
            ev_lit(es, func, false);
        } else {
            let v = ev(es, d.v);
            let cv = es_cell_ev(es, d.name);
            es_bind(es, d.name, evp(evs(v) | cv, evc(v)));
        };
        ev0()
    } else if (k == K.assign) {
        let a = node as Assign;
        let v = ev(es, a.v);
        if (es_local(es, a.name) >= 0) {
            es_join(es, a.name, v);
        } else if (!plain(types.bind_type(a.name))) {
            es_outer(es, a.name, v, node);
        };
        v
    } else if (k == K.block) {
        let b = node as Block;
        let last = ev0();
        let first = len(b.stmts);
        let i = 0;
        while (i < len(b.stmts)) {
            let stmt = b.stmts[i];
            if (stmt.k == K.un) {
                let u = stmt as Un;
                if (u.op == "defer") {
                    if (i < first) { first = i; };
                    last = ev0();
                    i++;
                    continue;
                };
            };
            last = ev(es, stmt);
            i++;
        };
        // Mutable captures can acquire fresh references after registration.
        while (i > first) {
            i--;
            if (b.stmts[i].k == K.un) {
                let u = b.stmts[i] as Un;
                if (u.op == "defer") { ev(es, u.e); };
            };
        };
        last
    } else if (k == K.kw_if) {
        let f = node as If;
        ev(es, f.cond);
        let t = ev(es, f.then);
        if (f.has_else) { t | ev(es, f.els) } else { t }
    } else if (k == K.kw_while) {
        let w = node as While;
        ev(es, w.cond);
        ev(es, w.body);
        es_loop(es, node);
        ev0()
    } else if (k == K.kw_for) {
        let f = node as For;
        ev(es, f.init);
        ev(es, f.cond);
        ev(es, f.step);
        ev(es, f.body);
        es_loop(es, node);
        ev0()
    } else if (k == K.kw_foreach) {
        let f = node as Foreach;
        let it = ev(es, f.iter);
        es_cell(es, f.name);
        es_bind(es, f.name, evp(evc(it), evc(it)));
        ev(es, f.body);
        es_loop(es, node);
        ev0()
    } else if (k == K.forrange) {
        let f = node as ForRange;
        ev(es, f.lo);
        ev(es, f.hi);
        es_cell(es, f.name);
        es_bind(es, f.name, ev0());
        ev(es, f.body);
        es_loop(es, node);
        ev0()
    } else if (k == K.opassign) {
        let o = node as OpAssign;
        // Compound assignment is a value too: ir_push and similar builders
        // return their array with a final `a += item`.
        ev_opassign(es, o)
    } else if (k == K.incdec) {
        let i = node as IncDec;
        if (types.unfold(facts.checked_type(ex_cu, i.tgt)).k == K.tbigint) {
            let a: OpAssign = { eid: 0, k: K.opassign, tgt: i.tgt, op: if (i.op == "++") { "+" } else { "-" },
                v: { eid: 0, k: K.num, v: "1", line: i.line, col: i.col }, line: i.line, col: i.col };
            let old = ev_opassign(es, a);
            if (i.pre) { evp(es_alloc(es), 0) } else { old }
        } else {
            ev(es, i.tgt);
            ev0()
        }
    } else if (k == K.idxassign) {
        let a = node as IdxAssign;
        let o = ev(es, a.arr);
        let key = ev(es, a.idx);
        let v = ev(es, a.v);
        let at = types.unfold(facts.checked_type(ex_cu, a.arr));
        // On a miss the map keeps the key as well as the value. Even a
        // heap allocation can retain a key borrowed from an inner region.
        let stored = v;
        if at.k == K.tmap {
            es_grow(es, evs(o), node);
            stored |= key
        }
        es_store(es, at.k == K.tptr ? E_GLOB : evs(o), stored, node);
        es_root(es, a.arr, stored);
        v
    } else if (k == K.dotassign) {
        let a = node as DotAssign;
        let o = ev(es, a.obj);
        let v = ev(es, a.v);
        es_store(es, evs(o), v, node);
        es_root(es, a.obj, v);
        v
    } else if (k == K.store) {
        let s = node as Store;
        ev(es, s.p);
        let v = ev(es, s.v);
        es_store(es, E_GLOB, v, node);
        v
    } else if (k == K.sliceassign) {
        let a = node as SliceAssign;
        let o = ev(es, a.arr);
        ev(es, a.lo);
        ev(es, a.hi);
        let v = ev(es, a.v);
        es_grow(es, evs(o), node);
        es_store(es, evs(o), v, node);
        es_root(es, a.arr, v);
        ev0()
    } else if (k == K.rectest) {
        let n = node as Narrow;
        ev(es, n.e);
        ev0()
    } else if (k == K.cast || k == K.convert) {
        let n = node as Narrow;
        ev_conversion(es, n)
    } else if (k == K.narrow) {
        let n = node as Narrow;
        let v = ev(es, n.e);
        // The member itself, or what the box around it holds. Nothing is copied.
        let t = types.unfold(facts.checked_type(ex_cu, node));
        if plain(t) { ev0() } else if t.k == K.trec || t.k == K.tunion { v } else { evp(evs(v) | evc(v), evs(v) | evc(v)) }
    } else if (k == K.matchend) {
        ev(es, (node as Wrap).e)
    } else if (k == K.ret) {
        let w = node as Wrap;
        ev_return(es, node, ev(es, w.e));
        ev0()
    } else {
        ev0()
    }
};

// `t op= v`. On a name: an array grows in place (its memory takes the
// element); a string, a bigint is a new value bound to the name. On a member
// or an element: the same, with the container taking the new value.
def ev_opassign(es: ESt, node: OpAssign) -> long {
    let tgt = node.tgt;
    let v = ev(es, node.v);
    let t = facts.checked_type(ex_cu, tgt);
    if (types.unfold(t).k == K.tptr) {
        // += and -= move the address within the same storage.
        return ev(es, tgt);
    };
    if (tgt.k == K.id) {
        let leaf = tgt as Leaf;
        let n = leaf.v;
        if (!plain(t)) {
            let uk = types.unfold(t).k;
            let loc = es_local(es, n) >= 0;
            if (uk == K.tarr) {
                let o = if (loc) { evs(es_name(es, n)) } else { E_GLOB };
                es_grow(es, o, node);
                es_store(es, o, v, node);
                es_join(es, n, evp(0, evs(v) | evc(v)));
            } else {
                let nv: long = evp(es_alloc(es), 0);
                if (loc) { es_join(es, n, nv); } else { es_outer(es, n, nv, node); };
            };
        };
        return ev(es, tgt);
    } else {
        let tv: long = ev0();
        let cont = E_GLOB;
        if (tgt.k == K.dot) {
            let d = tgt as Dot;
            let o = ev(es, d.obj);
            cont = evs(o);
            tv = if (plain(t)) { ev0() } else if (d.key == "ptr") { evp(evs(o) | evc(o), evc(o)) } else { evp(evc(o), evc(o)) };
        } else if (tgt.k == K.index) {
            let x = tgt as Index;
            let a = ev(es, x.arr);
            ev(es, x.idx);
            let at = types.unfold(facts.checked_type(ex_cu, x.arr));
            if at.k == K.tmap {
                if (es_alloc(es) == E_FRESH) {
                    es_hit(es, evs(a), tgt, if (es.mode == 0) { "keeps a map read's box in a map it was given or a global" } else { "this map read keeps a box of the entry in a map made outside the region (read it with '!' or test it with is_some)" });
                };
            };
            cont = evs(a);
            tv = if (at.k == K.tmap) { evp(es_alloc(es) | evc(a), evc(a)) } else if (plain(t)) { ev0() } else { evp(evc(a), evc(a)) };
        } else {
            tv = ev(es, tgt);
        };
        if (!plain(t)) {
            if (types.unfold(t).k == K.tarr) {
                es_grow(es, evs(tv), node);
                es_store(es, evs(tv), v, node);
            } else {
                es_store(es, cont, evp(es_alloc(es), 0), node);
            };
            es_root(es, tgt, v);
        };
        return tv;
    };
};

// What a call's result shares, from the callee's summary: `r` is the result
// as a value (evp: itself, what it reaches), in the callee's bits.
def fx_result(f: Fx, avs: [long], es: ESt) -> long {
    if (f.a) { es_alloc(es); };
    evp(fx_map(f.r & 4294967295, avs, es), fx_map(f.r >>> 32, avs, es))
};

// The callee's bits as the caller's: what it made lands where the caller
// allocates, a parameter is the argument (or what the argument reaches).
def fx_map(bits: long, avs: [long], es: ESt) -> long {
    let b = 0;
    if ((bits & E_FRESH) != 0) { b = es_alloc(es); };
    if ((bits & (E_GLOB | E_HEAP)) != 0) { b = b | E_GLOB; };
    let i = 0;
    while (i < len(avs)) {
        if ((bits & pbit(i)) != 0) { b = b | evs(avs[i]); };
        if ((bits & pcbit(i)) != 0) { b = b | evc(avs[i]); };
        i++;
    };
    // a parameter left to its default: a literal, made at the call
    while (i < 14) {
        if ((bits & (pbit(i) | pcbit(i))) != 0) { b = b | es_alloc(es); };
        i++;
    };
    b
};

// A call to a def with a summary.
def ev_apply(es: ESt, f: Fx, fname: str, args: [Node], avs: [long], node: Node) -> long {
    if (f.g) {
        let msg = "";
        if (es_want(es)) {
            msg = if (es.mode == 0) { "calls '" + edisp(fname) + "'" } else { "'" + edisp(fname) + "' may keep a reference or grow memory outside the region (it " + f.why + ")" };
        };
        es_fail(es, msg, node);
    };
    let i = 0;
    while (i < len(avs)) {
        let bit = pbit(i);
        let cbit = pcbit(i);
        if ((f.p & (bit | cbit)) != 0 && es.heap == 0) {
            let msg = "";
            if (es_want(es)) {
                msg = if (es.mode == 0) { "hands memory to '" + edisp(fname) + "', which grows or stores into it" } else { "'" + edisp(fname) + "' may grow or store into its argument " + (i + 1) as str + ", which was made outside the region" };
            };
            let obj = 0;
            if ((f.p & bit) != 0) { obj = evs(avs[i]); };
            if ((f.p & cbit) != 0) { obj = obj | evc(avs[i]); };
            // The summary records the destination but not which inputs
            // were stored. Include every possible source, even through
            // an alias that was bound before this call.
            es_write(es, obj, ev_all(avs) | (f.a ? E_FRESH : 0));
            es_hit(es, obj, node, msg);
        };
        if ((f.cp & (bit | cbit)) != 0) { es_fnval(es, args[i], avs[i], node); };
        i++;
    };
    fx_result(f, avs, es)
};

def ev_call(es: ESt, call: Call) -> long {
    let callee = call.callee;
    let args = call.args;
    if (callee.k == K.dot) {
        let dot = callee as Dot;
        let ok = types.unfold(facts.checked_type(ex_cu, dot.obj)).k;
        let o = ev(es, dot.obj);
        if dot.key == "view" && ok in [K.tarr, K.tarrfix, K.tview] {
            if args[0].k == K.array { ev_list(es, (args[0] as ArrLit).elems); }
            else if args[0].k == K.arrrep { ev(es, (args[0] as ArrRep).v); }
            else { ev(es, args[0]); }
            // The inline Result and all subviews retain the original array.
            return evp(evs(o), evs(o) | evc(o))
        }
        let avs = ev_list(es, args);
        if ok == K.tview {
            if plain(facts.checked_type(ex_cu, call)) { return ev0() }
            let refs = evc(o) | ev_all(avs);
            return evp(refs, refs)
        }
        let key = dot.key;
        if (ok == K.tstr) {
            if (key == "contains" || key == "count" || key == "index_of" || key == "last_index_of") { es_alloc(es); };
            let rt = types.str_method(key).ret;
            if (plain(rt)) { ev0() } else if (types.unfold(rt).k == K.tstr) { evp(es_alloc(es), 0) } else {
                let b = es_alloc(es);
                evp(b, b)
            }
        } else if ok == K.tmap && key == "put" {
            let stored = evp(ev_all(avs), 0);
            es_grow(es, evs(o), call);
            es_store(es, evs(o), stored, call);
            es_root(es, dot.obj, stored);
            ev0()
        } else if (ok == K.tarr || ok == K.tarrfix) {
            if (key == "push" || key == "enq" || key == "unshift" || key == "insert") {
                let b = ev_all(avs);
                es_grow(es, evs(o), call);
                es_store(es, evs(o), evp(b, 0), call);
                es_root(es, dot.obj, evp(b, 0));
                ev0()
            } else if (key == "pop" || key == "shift" || key == "deq" || key == "peek" || key == "remove") {
                if (key == "remove" && len(args) == 2) { evp(es_alloc(es), evc(o)) }
                else if (key != "remove") { evp(es_alloc(es), evc(o)) }
                else if (plain(facts.checked_type(ex_cu, call))) { ev0() } else { evp(evc(o), evc(o)) }
            } else {
                // the iterating methods call what they are given
                let i = 0;
                while (i < len(args)) {
                    es_fnval(es, args[i], avs[i], call);
                    i++;
                };
                let b = es_alloc(es);
                evp(b | evc(o), b | evc(o) | ev_all(avs))
            }
        } else {
            // a function kept in a field: whatever the object reaches
            let fv = evc(o);
            if (fv == 0) { fv = E_GLOB; };
            es_fnval(es, callee, evp(fv, 0), call);
            evp(E_FRESH | E_GLOB, E_FRESH | E_GLOB)
        }
    } else if (callee.k != K.id) {
        let cv = ev(es, callee);
        ev_arguments(es, call);
        es_fnval(es, callee, evp(evs(cv) | E_GLOB, 0), call);
        evp(E_FRESH | E_GLOB, E_FRESH | E_GLOB)
    } else {
        let leaf = callee as Leaf;
        let n = leaf.v;
        if (n == "region$" || n == "region$auto") {
            ev_list(es, args);
            ev0()
        } else if (n == "heap$") {
            es.heap = es.heap + 1;
            ev_list(es, args);
            es.heap = es.heap - 1;
            ev0()
        } else {
            let avs = ev_arguments(es, call);
            if (es_local(es, n) >= 0) {
                // a closure of the scope: walked where it was written
                let cv = es_name(es, n);
                es_fnval(es, callee, cv, call);
                let any = E_FRESH | E_GLOB | es.allp;
                if (plain(facts.checked_type(ex_cu, call))) { ev0() } else { evp(any, any) }
            } else if (n == "self") {
                let si = parser.nameix_get(ex_ix, es.me);
                if (es.lit > 0 || si < 0) {
                    if es.lit == 0 && si < 0 && es.mode == 1 {
                        es_fail(es, "cannot prove what this recursive callback keeps", call)
                    }
                    let any = E_FRESH | E_GLOB | es.allp;
                    if (plain(facts.checked_type(ex_cu, call))) { ev0() } else { evp(any, any) }
                } else {
                    let r = ev_apply(es, ex_fx[si], es.me, args, avs, call);
                    if (plain(facts.checked_type(ex_cu, call))) { ev0() } else { r }
                }
            } else if (parser.nameix_get(ex_ix, n) >= 0) {
                let fi = parser.nameix_get(ex_ix, n);
                let r = ev_apply(es, ex_fx[fi], n, args, avs, call);
                if (plain(facts.checked_type(ex_cu, call))) { ev0() } else { r }
            } else if (types.bind_kind(n) == "intrinsic" || types.bind_kind(n) == "" ) {
                ev_intrinsic(es, n, args, avs, call)
            } else {
                es_fnval(es, callee, evp(E_GLOB, 0), call);
                if (plain(facts.checked_type(ex_cu, call))) { ev0() } else { evp(E_FRESH | E_GLOB, E_FRESH | E_GLOB) }
            }
        }
    }
};

// The builtins (native.y INTRINSICS) and anything else bound to no def.
def ev_intrinsic(es: ESt, n: str, args: [Node], avs: [long], call: Call) -> long {
    if n.starts_with("str$") {
        // own.y's: a string with an owner is outside every region
        return n == "str$dup" || n == "str$keep" ? evp(es_alloc(es), 0) : n == "str$free" ? ev0() : evp(E_GLOB, 0)
    }
    if (n == "spawn" || n == "fork") {
        es_fail(es, if (es.mode == 0) { "starts a thread or a process" } else if (es.explicit) { "'" + n + "' inside a region (a region is one thread's, and a forked child would not have it)" } else { "" }, call);
        ev0()
    } else if (n == "push" || n == "prepend") {
        if (len(avs) > 1) {
            es_grow(es, evs(avs[0]), call);
            es_store(es, evs(avs[0]), avs[1], call);
            es_root(es, args[0], avs[1]);
        };
        ev0()
    } else if n == "ffi$bind" {
        // The bound closure carries the shared liveness cell, not just
        // an integer address. Both must survive as long as the closure.
        evp(es_alloc(es), ev_all(avs))
    } else if n == "ffi$callback" {
        // A native caller may keep this callback beyond the current call.
        es_store(es, E_GLOB, avs[1], call);
        ev0()
    } else if (n == "argv") {
        evp(E_GLOB, E_GLOB)
    } else if (n == "unwrap") {
        if (len(avs) > 0 && !plain(facts.checked_type(ex_cu, call))) { evp(evc(avs[0]), evc(avs[0])) } else { ev0() }
    } else if (n == "opt$val") {
        if (len(args) > 0) {
            let at = types.unfold(facts.checked_type(ex_cu, args[0]));
            if (at.k == K.topt || at.k == K.tvoid) {
                avs[0]
            } else {
                evp(es_alloc(es), ev_all(avs))
            }
        } else { ev0() }
    } else if (n == "some") {
        let b = ev_all(avs);
        evp(es_alloc(es), b)
    } else if (parser.output_name(n)) {
        foreach (arg in args) { if (types.output_alloc(n, facts.checked_type(ex_cu, arg))) { es_alloc(es); }; };
        ev0()
    } else if ((n == "join" && len(args) == 2) || n == "from_bytes") {
        // Both string builders copy the bytes. The one-argument thread
        // join is unrelated and can return a reference.
        evp(es_alloc(es), 0)
    } else if (n == "index_of" || n == "last_index_of") {
        es_alloc(es);
        ev0()
    } else if (plain(facts.checked_type(ex_cu, call))) {
        ev0()
    } else if (n == "ptr_from" || n == "jmp_at" || n == "mmio") {
        evp(E_GLOB | E_FRESH, E_GLOB | E_FRESH)
    } else if (types.bind_kind(n) == "" && !(n == "trim" || n == "join" || n == "split" || n == "keys"
        || n == "values" || n == "bytes" || n == "from_bytes" || n == "range" || n == "typeof" || n == "#fmt" || n == "mutex"
        || n == "sem" || n == "chr")) {
        // not a builtin this pass knows: anything
        es_fnval(es, call.callee, evp(E_GLOB, 0), call);
        evp(E_FRESH | E_GLOB, E_FRESH | E_GLOB)
    } else {
        // what it makes may be inside what it returns (split's strings)
        let b = ev_all(avs) | es_alloc(es);
        evp(b, b)
    }
};

def es_cell_ev(es: ESt, name: str) -> long {
    if (len(ex_caps) > 0 && name in ex_caps) {
        let ev = es_alloc(es);
        es.cells[name] = ev;
        ev
    } else { 0 }
}
def es_cell(es: ESt, name: str) -> void { es_cell_ev(es, name); }

def es_cap_prov_walk(es: ESt, n: Node, out: [long]) -> bool {
    let k = n.k;
    if (k == K.id || k == K.assign) {
        let name = k == K.id ? (n as Leaf).v : (n as Assign).name;
        if (es_local(es, name) >= 0) {
            let v = es_name(es, name);
            out[0] = out[0] | evs(v) | evc(v) | (es.cells[name] ?? 0);
        };
        if (k == K.id) { return false; };
    };
    true
}

def es_cap_prov(es: ESt, func: Func) -> long {
    let out: [long] = [0];
    parser.node_walk(func.body, (child: Node) => es_cap_prov_walk(es, child, out));
    out[0]
}
def esc_captured(name: str) -> bool { len(ex_caps) > 0 && name in ex_caps }
def esc_rebound(name: str) -> bool { name in ex_rebound }

// Only an immediate test or unwrap can skip an option box. Remember
// the exact operand, so a nested map access never inherits that proof.
let ex_direct: {long => bool} = {};
def direct_option(n: Node) -> bool { n.eid != 0 && n.eid in ex_direct }

def note_option(n: Node) -> void {
    if n.eid != 0 && (n.k == K.index || n.k == K.id) { ex_direct[n.eid] = true }
}

// Fill ex_caps: names are unique, so a name bound in one function and read in
// another is captured, unless the program's top level declares it.
type OptionSite = { id: long, arr: long };
def find_caps(n: Node, fn: long, owner: {str => long}, options: {str => OptionSite}) -> void {
    // One visitor per function, not one closure per node. Nested functions
    // get their own owner ID and must not be visited again by this walk.
    parser.node_walk(n, child => capture_visit(child, fn, owner, options))
}

def capture_visit(n: Node, fn: long, owner: {str => long}, options: {str => OptionSite}) -> bool {
    let k = n.k;
    if k == K.id || k == K.assign {
        let name = k == K.id ? (n as Leaf).v : (n as Assign).name;
        if (owner[name] ?? fn) != fn { ex_caps[name] = true }
        if k == K.id {
            if len(options) > 0 && !direct_option(n) { options.remove(name) }
            return false
        }
        ex_rebound[name] = true
    } else if k == K.call {
        let c = n as Call;
        if len(c.args) == 1 && (is_named(c.callee, "unwrap") || is_named(c.callee, "is_some")) { note_option(c.args[0]) }
    } else if k == K.bin {
        let b = n as Bin;
        if b.op == "==" || b.op == "!=" {
            if is_named(b.l, "none") { note_option(b.r) }
            if is_named(b.r, "none") { note_option(b.l) }
        }
    } else if k == K.addr && (n as Wrap).e.k == K.id {
        ex_rebound[((n as Wrap).e as Leaf).v] = true
    } else if k == K.func {
        for p in (n as Func).params { owner[p] = n.eid }
        find_caps((n as Func).body, n.eid, owner, options);
        return false
    } else if k == K.decl {
        let d = n as Decl;
        if d.v.k != K.func { owner[d.name] = fn }
        if d.v.k == K.index && d.v.eid != 0 { options[d.name] = { id: d.v.eid, arr: (d.v as Index).arr.eid } }
    }
    else if k == K.kw_foreach { owner[(n as Foreach).name] = fn }
    else if k == K.forrange { owner[(n as ForRange).name] = fn }
    else if k == K.trycatch { owner[(n as TryCatch).name] = fn }
    true
}

// ── 1. summaries ─────────────────────────────────────────────────────────

// Walk a scope until no binding changed after it was read (at most a few
// times: the bit sets only grow).
def es_run(es: ESt, body: Node) -> long {
    let v = ev(es, body);
    let n = 0;
    while (es.again && n < 20) {
        es.again = false;
        let i = 0;
        while (i < len(es.rd)) {
            es.rd[i] = false;
            i++;
        };
        es.errs = [];
        es.esc = false;
        es.rec = false;
        v = ev(es, body);
        n++;
    };
    if (es.again) { es_fail(es, "is too tangled for the region check", body); };
    v
};

def fx_of_def(d: EDef, rec: bool) -> Fx {
    let es = es_new(0);
    es.pooled = d.func.eid in ex_cu.store.cold;
    es.rec = rec;
    let func = d.func;
    es.me = d.name;
    let ps = func.params;
    let i = 0;
    while (i < len(ps)) {
        es.allp = es.allp | pbit(i) | pcbit(i);
        i++;
    };
    i = 0;
    while (i < len(ps)) {
        es_cell(es, ps[i]);
        es_bind(es, ps[i], evp(pbit(i), pcbit(i)));
        i++;
    };
    let v = es_run(es, func.body);
    let r = es.r | v;
    if (plain(func.ret) && func.ret.k != K.tinfer && func.ret.k != K.tunk) { r = 0; };
    { g: es.g, p: es.p, r: r, a: es.a, cp: es.cp, why: es.why }
};

// The std aliases of the scalar runtime helpers neither allocate, keep an
// argument nor return a reference. Both lifetime analyses need this same
// boundary.
def numeric_runtime(label: str) -> bool {
    label in ["y_num_min", "y_num_max", "y_num_abs", "y_num_clamp", "y_num_fmin", "y_num_fmax", "y_num_fabs",
        "y_num_fclamp", "y_num_emin", "y_num_emax", "y_num_eabs", "y_num_eclamp",
        "y_num_umin", "y_num_umax", "y_num_uclamp", "y_decimal"]
};

// A ndef's body is not here to read. Unless audited, it may allocate
// and return what it is given; it keeps nothing.
def fx_ndef(label: str) -> Fx {
    if (numeric_runtime(label)) {
        { g: false, p: 0, r: 0, a: false, cp: 0, why: "" }
    } else if label in ["y_bigint_abs", "y_bigint_min", "y_bigint_max", "y_bigint_clamp"] {
        let alloc = label == "y_bigint_abs";
        let bits = alloc ? E_PARAMS | E_FRESH : E_PARAMS;
        { g: false, p: 0, r: evp(bits, bits), a: alloc, cp: 0, why: "" }
    } else if (label == "y_bytes_zero") {
        { g: false, p: 0, r: E_FRESH, a: true, cp: 0, why: "" }
    } else {
        { g: false, p: 0, r: evp(E_FRESH | E_GLOB | E_PARAMS, E_FRESH | E_GLOB | E_PARAMS), a: true, cp: 0, why: "" }
    }
};

def fx_same(a: Fx, b: Fx) -> bool {
    a.g == b.g && a.p == b.p && a.r == b.r && a.a == b.a && a.cp == b.cp
};

// Include named callbacks as well as direct calls. ev_apply may read the
// summary of a function passed as a value, even through a recursive call.
def ex_collect_callees(d: long, seen: [long], todo: [Node]) -> [long] {
    facts.open_func(ex_cu, ex_defs[d].func);
    todo += ex_defs[d].func.body;
    let edges: [long] = [];
    let push = (child: Node) => { todo += child; };
    while len(todo) > 0 {
        let n = todo[len(todo) - 1];
        todo.remove(len(todo) - 1);
        if n.k == K.id {
            let name = (n as Leaf).v;
            let fi = name == "self" ? ex_defs[d].fx : parser.nameix_get(ex_ix, name);
            if fi >= 0 {
                let to = ex_dof[fi];
                if to >= 0 && seen[to] != d {
                    edges += to
                    seen[to] = d
                }
            }
        } else { node_each_child(n, push) }
    }
    edges
}

// A cached transfer participates in the same SCC iteration. The hook also
// records the loop candidates produced by a first visit.
type EscapeStep = (EDef, bool, [Node], [str]) -> Fx;
def summarise(step: EscapeStep) -> void {
    let n = len(ex_defs);
    let seen: [long] = [];
    let edges: [[long]] = [];
    let callers: [[long]] = [];
    let queued: [bool] = [];
    let first: [bool] = [];
    for i in 0..n {
        let empty: [long] = [];
        callers += empty
        seen += -1
        first += true
        queued += false
    }
    let todo: [Node] = [];
    for d in 0..n { edges += ex_collect_callees(d, seen, todo) }
    ex_rounds = 0;
    for group in graph.components(edges) {
        let root = group[0];
        if len(group) == 1 && !(root in edges[root]) {
            let item = ex_defs[root];
            if item.func.label == "" {
                facts.open_func(ex_cu, item.func);
                ex_fx[item.fx] = step(item, true, ex_loops, ex_lme)
                ex_rounds++
            }
            continue
        }
        // Only intra-component edges can require re-evaluation.
        let work = group[:];
        for d in group { seen[d] = n; queued[d] = true }
        for d in group {
            for to in edges[d] { if seen[to] == n { callers[to] += d } }
        }
        for d in group { seen[d] = -1 }
        let head = 0;
        while head < len(work) {
            if ex_rounds >= 30 * n + 100 {
                for item in ex_defs {
                    let f = ex_fx[item.fx];
                    f.g = true
                    f.why = "is too tangled for the region check"
                }
                return
            }
            let d = work[head];
            head++
            queued[d] = false
            let item = ex_defs[d];
            facts.open_func(ex_cu, item.func);
            let f = step(item, first[d], ex_loops, ex_lme);
            first[d] = false
            ex_rounds++
            if !fx_same(f, ex_fx[item.fx]) {
                ex_fx[item.fx] = f
                for caller in callers[d] {
                    if !queued[caller] { queued[caller] = true; work += caller }
                }
            }
        }
    }
}

// ── 2. the explicit regions ──────────────────────────────────────────────

let ex_errs: [Diag] = [];
let ex_self = "";

def region_check(body: Node, explicit: bool, loop_var: str = "") -> ESt {
    let es = es_new(1);
    es.explicit = explicit;
    es.me = ex_self;
    if (loop_var != "" && esc_captured(loop_var)) {
        es_cell(es, loop_var);
        es_bind(es, loop_var, ev0());
    };
    es_run(es, body);
    es
};

def is_named(node: Node, n: str) -> bool {
    if (node.k == K.id) {
        let leaf = node as Leaf;
        leaf.v == n
    } else { false }
};

// Evaluation cannot transfer control out of the expression. Nested
// functions have their own return and loop targets.
def no_jump(node: Node) -> bool {
    if (node.k == K.func) { return true; };
    if (node.k == K.ret || node.k == K.kw_break || node.k == K.kw_continue) { return false; };
    if (node.k == K.un) { let u = node as Un; if (u.op == "try") { return false; }; };
    let safe = true;
    node_each_child(node, (child: Node) => { if (!no_jump(child)) { safe = false; }; });
    safe
};

// A region whose only statement exits the process has no observer after its
// lifetime ends. Its callees may keep scratch in globals until that exit.
// Keep this syntactic: a user function named exit may return normally.
def esc_process_region(node: Node) -> bool {
    if (node.k != K.call) { return false; };
    let c = node as Call;
    if (!is_named(c.callee, "region$") || len(c.args) != 1 || c.args[0].k != K.block) { return false; };
    let b = c.args[0] as Block;
    if (len(b.stmts) == 0 || len(b.stmts) > 2 || b.stmts[0].k != K.call) { return false; };
    if (len(b.stmts) == 2 && b.stmts[1].k != K.void) { return false; };
    let e = b.stmts[0] as Call;
    let kind = types.bind_kind("exit");
    is_named(e.callee, "exit") && (kind == "intrinsic" || kind == "")
        && len(e.args) == 1 && no_jump(e.args[0])
};

def check_regions(node: Node, top: bool = false) -> void {
    parser.node_walk(node, child => region_visit(child, top && child == node))
}

def region_visit(node: Node, top: bool) -> bool {
    if node.k == K.func {
        // As for capture analysis, visit the body, not unexpanded defaults.
        check_regions((node as Func).body);
        return false
    }
    if (node.k == K.decl) {
        let d = node as Decl;
        if (d.v.k == K.func && d.kind == "def") {
            let saved = ex_self;
            ex_self = d.name;
            check_regions((d.v as Func).body);
            ex_self = saved;
            return false
        }
    } else if (node.k == K.call) {
        let c = node as Call;
        if (is_named(c.callee, "region$") && len(c.args) == 1) {
            if (!top || !esc_process_region(node)) {
                let es = region_check(c.args[0], true);
                ex_errs += es.errs;
            };
        };
    }
    true
};

// ── 3. automatic regions ─────────────────────────────────────────────────

// Match gen_opassign_arr's bulk path. Only the temporary slice header
// disappears. The source and both bounds still have their usual effects.
def extend_slice(a: OpAssign) -> bool {
    if a.op != "+" || a.v.k != K.slice || a.tgt.k != K.id { return false }
    let s = a.v as Slice;
    if s.arr.k != K.id { return false }
    let dst = types.bind_type((a.tgt as Leaf).v);
    let src = types.bind_type((s.arr as Leaf).v);
    dst.k == K.tarr && (src.k == K.tarr || src.k == K.tarrfix)
        && types.teq(types.arr_elem_of(dst), types.arr_elem_of(src))
}

// The emitter opens a loop region before the first condition and closes
// it after the last test. Keep its marker in sync with lifetime.y.
def auto_is(body: Node) -> bool {
    if body.k != K.block { return false }
    let xs = (body as Block).stmts;
    len(xs) > 0 && xs[0].k == K.call && is_named((xs[0] as Call).callee, "region$auto")
}

// Region insertion happens after checking. Never reuse the enclosing
// block's identity for a newly synthesized expression.
def auto_id(t: Type) -> long {
    let id = facts.fresh_eid(ex_cu);
    facts.set_type_at(ex_cu, id, t);
    id
}

def auto_void() -> long { auto_id({ k: K.tvoid }) }

// Every placement replaces the statements of one block. Kept, so that own.y
// can rewrite the program as it was written: a rewrite changes what functions
// store, and with it what the placements were proved from.
type AutoUndo = { body: Block, was: [Node] };
let ex_undo: [AutoUndo] = [];
let ex_original: {long => BodyTape} = {};
let ex_changes = 0;

// Keep one pre-placement tape per changed body, never pointers into the
// decoder. Undo restores the snapshot before ownership starts.
def save_placements(f: Func, mark: long) -> void {
    if mark == len(ex_undo) || !(f.eid in ex_cu.store.cold) { return }
    let first = !(f.eid in ex_original);
    if first { ex_original[f.eid] = ex_cu.store.cold[f.eid]! }
    while len(ex_undo) > mark { ex_undo.remove(len(ex_undo) - 1) }
    facts.save_body(ex_cu, f, first)
}
def auto_put(body: Block, stmts: [Node]) -> void {
    ex_changes++;
    ex_undo += { body: body, was: body.stmts };
    body.stmts = stmts
}
def esc_edits() -> {long => bool} {
    let changed: {long => bool} = {};
    for edit in ex_undo { changed[edit.body.eid] = true }
    changed
}
def esc_undo() -> void {
    facts.close_body(ex_cu.store);
    for id, t in ex_original { ex_cu.store.cold[id] = t }
    ex_original = {};
    while len(ex_undo) > 0 {
        let u = ex_undo[len(ex_undo) - 1];
        ex_undo.remove(len(ex_undo) - 1);
        u.body.stmts = u.was
    }
}

def auto_own(name: str, value: Node) -> Node {
    { eid: auto_id({ k: K.tstr }), k: K.call, callee: { eid: auto_void(), k: K.id, v: name, line: value.line, col: value.col },
        args: [value], names: [], order: [], line: value.line, col: value.col }
}

def auto_region(value: Node) -> Node {
    { eid: auto_void(), k: K.call, callee: { eid: auto_void(), k: K.id, v: "region$auto", line: value.line, col: value.col },
        args: [value], names: [], order: [], line: value.line, col: value.col }
}

// When an iteration finishes by growing an outer array, only the array
// buffer has to survive. Evaluate the prefix, receiver and scalar in order,
// then close the region before the push. The two slots live outside it.
def auto_append(body: Block) -> void {
    let xs = body.stmts;
    let end = len(xs);
    while end > 0 && xs[end - 1].k == K.void { end-- }
    if end == 0 { return }
    let last = xs[end - 1];
    let dest = last;
    let value = last;
    let op = "push";
    if last.k == K.opassign {
        let a = last as OpAssign;
        dest = a.tgt;
        value = a.v;
        if a.op == "*" { op = "prepend" }
        else if a.op != "+" { return }
    } else if last.k == K.call {
        let c = last as Call;
        if c.callee.k != K.dot || len(c.args) != 1 { return }
        let d = c.callee as Dot;
        if d.key == "unshift" { op = "prepend" }
        else if d.key != "push" { return }
        dest = d.obj;
        value = c.args[0]
    } else { return }
    if dest.k != K.id { return }
    let arr = types.unfold(facts.checked_type(ex_cu, dest));
    if arr.k != K.tarr { return }
    let elem = (arr as TOf).of;
    let lent = last.eid in ex_lends && types.unfold(elem).k == K.tstr;
    // Exclude bulk extension, boxing and every reference-valued element.
    if !lent && (!plain(elem) || !plain(facts.checked_type(ex_cu, value))) { return }
    let name = (dest as Leaf).v;
    let prefix = xs[:end - 1];
    for stmt in prefix {
        // These actions must run after the push, in the original scope.
        if stmt.k == K.un && (stmt as Un).op == "defer" { return }
        if stmt.k == K.decl && (stmt as Decl).name == name { return }
    }
    let push: Call = { eid: auto_id(arr), k: K.call, callee: { eid: auto_id({ k: K.tfunc, args: [arr, elem], ret: arr, eff: 0 }), k: K.id, v: op, line: last.line, col: last.col },
        args: [dest, value], names: [], order: [], line: last.line, col: last.col };
    auto_finish(body, prefix, push, [arr, elem], last.k == K.opassign ? name : "", lent)
}

// A call that grows an argument can still consume temporary inputs. Save
// its arguments in evaluation order, then invoke it after releasing the
// scratch. Limit this to direct calls with exact argument types so no
// implicit allocation or default argument crosses the boundary.
def auto_call(body: Block, c: Call) -> void {
    if c.callee.k != K.id || len(c.args) == 0 { return }
    let name = (c.callee as Leaf).v;
    if types.bind_kind(name) != "func" || parser.nameix_get(ex_ix, name) < 0 { return }
    let ft = types.unfold(types.bind_type(name));
    if ft.k != K.tfunc { return }
    let params = (ft as TFunc).args;
    if len(params) != len(c.args) { return }
    if len(c.order) != 0 && len(c.order) != len(c.args) { return }
    for i in 0..len(c.args) {
        let arg = c.args[i];
        let t = params[i];
        if !plain(t) {
            // A borrowed container may survive the split. auto_finish checks
            // the saved value as an outer store, including its contents.
            if arg.k != K.id || !(types.unfold(t).k in [K.tarr, K.trec, K.tmap, K.tset]) { return }
        }
        if !types.teq(t, facts.checked_type(ex_cu, arg)) || facts.checked_alloc(ex_cu, arg) { return }
    }
    auto_finish(body, body.stmts[:len(body.stmts) - 1], c, params, "")
}

def auto_slot(name: str, typ: Type, at: Node) -> Node {
    { eid: auto_void(), k: K.decl, kind: "let", name, typ,
        v: { eid: auto_id({ k: K.tlong }), k: K.num, v: "0", line: at.line, col: at.col },
        line: at.line, col: at.col, nline: at.line, ncol: at.col }
}

// Save argument values outside the region. Checking the assignments as
// outer stores proves that none of them can point into the freed memory.
// Only += and *= write the original receiver back after the operation.
// A lent string leaves the region as a copy, for whoever holds the array.
def auto_finish(body: Block, prefix: [Node], c: Call, params: [Type], writeback: str, lent: bool = false) -> void {
    let slots: [Node] = [];
    let args: [Node] = [];
    for i in 0..len(c.args) {
        let id = "$arg" + ex_wrapped as str + "_" + i as str;
        slots += auto_slot(id, params[i], c)
        args += { eid: auto_id(params[i]), k: K.id, v: id, line: c.line, col: c.col }
    }
    for i in 0..len(args) {
        let j = len(c.order) == 0 ? i : c.order[i];
        let slot = (args[j] as Leaf).v;
        let value = c.args[j];
        if lent && j == 1 {
            value = auto_own("str$hold", value);
            args[j] = auto_own("str$keep", args[j])
        }
        prefix += { eid: auto_void(), k: K.assign, name: slot, v: value, line: c.line, col: c.col }
    }
    let inner: Node = { ...body, eid: auto_void(), stmts: prefix };
    let es = region_check(inner, false);
    if es.esc || !es.a { return }
    if lent { ex_lent[args[1].eid] = true }
    slots += auto_region(inner);
    let call: Node = { ...c, args: args };
    if writeback == "" { slots += call }
    else { slots += { eid: auto_void(), k: K.assign, name: writeback, v: call, line: c.line, col: c.col } }
    auto_put(body, slots);
    ex_wrapped++
}

// Names are unique after renaming. Count writes and closure captures as
// uses too. A block split must never shorten a live binding's frame slot.
def last_uses(node: Node, at: long, ends: {str => long}) -> void {
    if node.k == K.id { ends[(node as Leaf).v] = at; return }
    if node.k == K.assign { ends[(node as Assign).name] = at }
    node_each_child(node, (child: Node) => last_uses(child, at, ends))
}

// When the whole scope cannot be reclaimed, try contiguous groups ending
// after the last use of all their declarations. Recheck each group with
// the rest of the function treated as outside memory. Keep the function's
// tail value and the registration scope of deferred actions intact.
def auto_groups(body: Block, dropped: bool) -> void {
    let xs = body.stmts;
    let ends: {str => long} = {};
    for i in 0..len(xs) {
        let s = xs[i];
        if s.k == K.un && (s as Un).op == "defer" { return }
        if s.k == K.decl && (s as Decl).v.k == K.func { return }
        last_uses(s, i, ends)
    }
    let out: [Node] = [];
    let first = 0;
    let end = 0;
    let live = 0;
    for i in 0..len(xs) {
        let s = xs[i];
        if s.k == K.decl {
            let d = s as Decl;
            let last = ends[d.name] ?? i;
            if last > live { live = last }
            // A scalar can carry the result of a scratch computation across
            // the boundary. Its cell must not be shared with a closure.
            if last > end && (esc_captured(d.name) || !plain(types.bind_type(d.name))) { end = last }
        }
        if i < end { continue }
        let group: Block = { ...body, stmts: xs[first:i + 1] };
        let discard = dropped || i + 1 < len(xs);
        let es = region_check(group, false);
        if i < live && es.esc {
            // Fall back to the original group without retrying every prefix.
            end = live;
            continue
        }
        if !es.esc && es.a && discard {
            // Only move the slot. Keep the initializer in evaluation order,
            // including any early exits. The group owns a slice of xs.
            if i < live {
                for j in 0..len(group.stmts) {
                    let stmt = group.stmts[j];
                    if stmt.k != K.decl { continue }
                    let d = stmt as Decl;
                    if (ends[d.name] ?? i) <= i { continue }
                    out += auto_slot(d.name, types.bind_type(d.name), d);
                    group.stmts[j] = { eid: auto_void(), k: K.assign, name: d.name, v: d.v, line: d.line, col: d.col }
                }
            }
            // Keep this distinct from the marker for a whole loop, which
            // also covers its condition and step.
            group.eid = auto_void();
            out += { ...group, eid: auto_void(), stmts: [auto_region(group)] };
            ex_wrapped++
        } else {
            if es.esc {
                if discard && s.k == K.kw_if {
                    let branch = s as If;
                    if branch.then.k == K.block { self(branch.then as Block, true) }
                    if branch.has_else && branch.els.k == K.block { self(branch.els as Block, true) }
                } else if discard && s.k == K.block { self(s as Block, true) }
                else if s.k == K.call && (s as Call).callee.k == K.id { auto_call(group, s as Call) }
                else if discard || s.k == K.opassign { auto_append(group) }
            }
            out += group.stmts
        }
        first = i + 1;
        live = i
    }
    auto_put(body, out)
}

// Split a small loop-local literal into scalar slots when every use is
// a constant in-bounds read. The emitter still evaluates every element,
// once and in order. Any alias, write, address or capture needs the array.
def loop_slots(body: Block) -> void {
    let sizes: {str => long} = {};
    for stmt in body.stmts {
        if stmt.k != K.decl { continue }
        let d = stmt as Decl;
        if d.v.k != K.array || esc_captured(d.name) || esc_rebound(d.name) { continue }
        let elems = (d.v as ArrLit).elems;
        if len(elems) == 0 || len(elems) > 8 || facts.checked_alloc(ex_cu, d.v) { continue }
        let t = types.unfold(types.bind_type(d.name));
        if t.k != K.tarr || types.unfold(types.arr_elem_of(t)).k != K.tlong { continue }
        sizes[d.name] = len(elems)
    }
    if len(sizes) == 0 { return }
    parser.node_walk(body, n => {
        if n.k == K.id {
            sizes.remove((n as Leaf).v)
            return false
        }
        let target = n;
        if n.k == K.addr { target = (n as Wrap).e }
        else if n.k == K.incdec { target = (n as IncDec).tgt }
        else if n.k == K.opassign { target = (n as OpAssign).tgt }
        if target.k == K.index {
            let x = target as Index;
            if x.arr.k == K.id && x.idx.k == K.num && n.k == K.index {
                let key = (x.idx as Leaf).v;
                let size = sizes[(x.arr as Leaf).v] ?? 0;
                if len(key) == 1 && key[0] >= '0' && key[0] - '0' < size { return false }
            }
            if x.arr.k == K.id { sizes.remove((x.arr as Leaf).v) }
        }
        true
    });
    for name in sizes { ex_cu.scalar_arrays[name] = true }
}

def auto_loop(loop: Node) -> void {
    let k = loop.k;
    let parts: [Node] = [];
    let body = loop;
    let name = "";
    if (k == K.kw_while) {
        let w = loop as While;
        parts += w.cond;
        body = w.body;
    } else if (k == K.kw_for) {
        let f = loop as For;
        parts += f.cond;
        parts += f.step;
        body = f.body;
    } else if (k == K.kw_foreach) {
        let f = loop as Foreach;
        name = f.name;
        body = f.body;
    } else if (k == K.forrange) {
        let f = loop as ForRange;
        name = f.name;
        body = f.body;
    };
    if body.k != K.block { return }
    loop_slots(body as Block);
    parts += body;
    let all: Node = { eid: 0, k: K.block, stmts: parts, line: body.line, col: body.col };
    let es = region_check(all, false, name);
    if !es.esc && (es.a || esc_captured(name)) {
        ex_wrapped++;
        let blk = body as Block;
        let inner: Node = { ...blk, eid: auto_void() };
        auto_put(blk, [auto_region(inner)])
    } else if es.esc {
        let before = ex_wrapped;
        auto_append(body as Block);
        if ex_wrapped == before { auto_groups(body as Block, true) }
    }
}

// Named functions have their own summary walk. Top-level callback literals
// have no such pass, so visit their loops here.
def auto_loops(node: Node) -> void {
    let k = node.k;
    if (k == K.decl) {
        let d = node as Decl;
        if (d.v.k != K.func) { self(d.v); };
    } else if (k == K.func) {
        self((node as Func).body)
    } else if (k == K.kw_while) {
        let w = node as While;
        self(w.body);
        auto_loop(node);
    } else if (k == K.kw_for) {
        let f = node as For;
        self(f.body);
        auto_loop(node);
    } else if (k == K.kw_foreach) {
        let f = node as Foreach;
        self(f.body);
        auto_loop(node);
    } else if (k == K.forrange) {
        let f = node as ForRange;
        self(f.body);
        auto_loop(node);
    } else {
        node_each_child(node, child => auto_loops(child));
    };
};

// ── the unit ─────────────────────────────────────────────────────────────

// One unit: `xnames`/`xfx` are the externs the unit calls and their summaries
// (fx_decode), `tops` the names of its top-level defs. Returns the errors of
// its explicit regions; when `auto` is on, the loop bodies that qualify are
// wrapped in place; esc_exports then gives the top-level defs' summaries.
def esc_find_caps(stmts: [Node], checked?: CheckedUnit) -> {str => OptionSite} {
    let options: {str => OptionSite} = {};
    ex_caps = {};
    ex_rebound = {};
    ex_direct = {};
    let owner: {str => long} = {};
    for s in stmts {
        if let some(cu) = checked { facts.open_stmt(cu, s) }
        // a top-level `let` is a static cell, closure or not
        if s.k == K.decl { find_caps((s as Decl).v, 0, owner, options) } else { find_caps(s, 0, owner, options) }
    }
    options
};

def esc_unit(stmts: [Node], dnames: [str], dfuncs: [Func], cu: CheckedUnit, xnames: [str], xfx: [str], auto: bool, step: EscapeStep) -> [Diag] {
    ex_ix = parser.nameix_new(256);
    ex_fx = [];
    ex_defs = [];
    ex_cu = cu;
    ex_work = es_work();
    cu.scalar_arrays = {};
    cu.local_options = {};
    ex_has_region = cu.saw_region;
    ex_loops = [];
    ex_lme = [];
    ex_dof = [];
    ex_errs = [];
    ex_self = "";
    ex_wrapped = 0;
    ex_undo = [];
    ex_changes = 0;
    ex_original = {};
    let i = 0;
    while (i < len(xnames)) {
        parser.nameix_put(ex_ix, xnames[i], len(ex_fx));
        ex_fx += fx_decode(xfx[i]);
        ex_dof += -1;
        i++;
    };
    i = 0;
    while (i < len(dnames)) {
        let func = dfuncs[i];
        ex_dof += len(ex_defs);
        ex_defs += { name: dnames[i], func: func, fx: len(ex_fx) };
        parser.nameix_put(ex_ix, dnames[i], len(ex_fx));
        ex_fx += if (len(func.label) > 0) { fx_ndef(func.label) } else { fx_new() };
        i++;
    };
    // Collect candidates during the capture walk, including nested blocks
    // such as the temporary introduced by ??. Only tests and unwrap may
    // read a frame-backed option, and the payload must need no conversion.
    let options = esc_find_caps(stmts, cu);
    for name, site in options {
        let id = site.id;
        if esc_captured(name) || esc_rebound(name) || (facts.flags_at(cu, id) & 1) != 0 { continue }
        let t = types.unfold(facts.checked_type_at(cu, site.arr));
        if t.k != K.tmap || types.unfold((t as TMap).of).k != K.tlong { continue }
        let bound = types.unfold(types.bind_type(name));
        if bound.k == K.topt && types.unfold((bound as TOf).of).k == K.tlong {
            cu.local_options[id] = true
        }
    }
    summarise(step);
    i = 0;
    while (ex_has_region && i < len(stmts)) {
        facts.open_stmt(cu, stmts[i]);
        check_regions(stmts[i], true);
        i++;
    };
    if (auto && len(ex_errs) == 0) {
        // the loops of the defs (es_loop), then those of the top level
        i = 0;
        while (i < len(ex_loops)) {
            ex_self = ex_lme[i];
            if ex_loops[i].k != K.void { auto_loop(ex_loops[i]); i++; continue }
            let f = ex_defs[ex_dof[parser.nameix_get(ex_ix, ex_self)]].func;
            facts.open_func(cu, f);
            let loops: {long => Node} = {};
            node_walk(f.body, n => {
                if n.k in [K.kw_for, K.kw_while, K.kw_foreach, K.forrange] { loops[n.eid] = n }
                true
            });
            let mark = len(ex_undo);
            while i < len(ex_loops) && ex_lme[i] == ex_self && ex_loops[i].k == K.void {
                auto_loop(loops[ex_loops[i].eid]!);
                i++
            }
            save_placements(f, mark)
        };
        ex_self = "";
        i = 0;
        while (i < len(stmts)) {
            let st = stmts[i];
            let isfn = false;
            if (st.k == K.decl) {
                let d = st as Decl;
                isfn = d.v.k == K.func;
            };
            if (!isfn) { auto_loops(st); };
            i++;
        };
    };
    ex_errs
};

// The summary of the unit's def `name` as the pack stores it, or "" for none.
def esc_export(name: str) -> str {
    let i = parser.nameix_get(ex_ix, name);
    if (i < 0) { "" } else { fx_encode(ex_fx[i]) }
};

def esc_wrapped() -> long { ex_wrapped };

// No rollback or region placement after the emitter takes ownership.
def esc_finish_tree() -> void {
    ex_original = {};
    ex_defs = [];
    ex_loops = [];
    ex_undo = [];
    ex_cu = facts.checked_empty()
}

// Whether a call to the extern `name` may keep its argument `i`, or change
// what it holds.
def esc_keeps(name: str, i: long) -> bool {
    let at = parser.nameix_get(ex_ix, name);
    if at < 0 { return true }
    let f = ex_fx[at];
    f.g || (f.p & (pbit(i) | pcbit(i))) != 0
}

// The second run over a program own.y rewrote. `lends` holds the statements
// that grow an array of strings which keeps them all: auto_append may hand it a
// string made in the region. The strings it hands over, by expression, go to
// `lent`.
def esc_owned(lends: {long => bool}, lent: {long => bool}) -> void {
    ex_lends = lends;
    ex_lent = lent
}

def auto_function(b: Block, rt: Type) -> void {
    let value: Node = { ...b, eid: auto_id(rt) };
    if rt.k != K.tvoid { value = { eid: auto_void(), k: K.ret, e: value, line: b.line, col: b.col } }
    auto_put(b, [auto_region(value)])
}

// Anonymous callbacks have no exported summary. Check their bodies as
// independent scopes: captures and parameters live outside the invocation.
// A scalar tail cannot carry scratch back to the higher-order caller.
def esc_callback(func: Func) -> bool {
    if func.body.k != K.block { return false }
    let rt = func.ret;
    if rt.k == K.tnone || rt.k == K.tinfer || rt.k == K.tunk { rt = facts.checked_ret(ex_cu, func) }
    if !plain(rt) { return false }
    let es = region_check(func.body, false);
    if es.esc || !es.a { return false }
    auto_function(func.body as Block, rt);
    true
}

// A call can have a shorter lifetime than its enclosing loop. Prefer one
// region per invocation. A helper that grows caller-owned memory may still
// have smaller groups of temporaries that die before the growth.
def esc_functions(eligible: NameIx) -> bool {
    let before = ex_changes;
    foreach (d in ex_defs) {
        let f = ex_fx[d.fx];
        if !f.a || len(d.func.label) > 0 || parser.nameix_get(eligible, d.name) < 0 { continue }
        facts.open_func(ex_cu, d.func);
        let body = d.func.body;
        if body.k != K.block { continue }
        let mark = len(ex_undo);
        let b = body as Block;
        if len(b.stmts) == 0 { continue }
        let rt = d.func.ret;
        if rt.k == K.tnone || rt.k == K.tinfer || rt.k == K.tunk { rt = facts.checked_ret(ex_cu, d.func) }
        if !f.g && f.p == 0 && f.cp == 0 && ((evs(f.r) | evc(f.r)) & E_FRESH) == 0 {
            auto_function(b, rt)
        } else if f.g || f.p != 0 {
            ex_self = d.name;
            auto_groups(b, rt.k == K.tvoid);
            ex_self = ""
        }
        save_placements(d.func, mark)
    }
    ex_changes != before
}

// L6 includes writes through aliases and calls from recursive functions, L7
// the cells of captured bindings.
// L10 includes references retained as map keys.
const FX_VERSION = "L10";

// g, p, r, a, cp and why, tab-separated.
def fx_encode(f: Fx) -> str {
    (if (f.g) { "1" } else { "0" }) + "\t" + f.p as str + "\t" + f.r as str + "\t" + (if (f.a) { "1" } else { "0" }) + "\t" + f.cp as str + "\t" + f.why
};

def num_of(s: str) -> long {
    let v = s to long;
    if (v == none) { 0 } else { unwrap(v) }
};

def fx_decode(s: str) -> Fx {
    // split drops a trailing empty field: an empty `why`
    let ps = split(s, "\t");
    if (len(ps) == 5) { ps += ""; };
    // Older result proofs must not justify an arena even in a GC-enabled
    // caller. They can miss references written through a different alias.
    if (len(ps) < 9 || ps[6] != FX_VERSION) {
        { g: true, p: 0, r: evp(E_GLOB, E_GLOB), a: true, cp: 0, why: "is not known to the region check" }
    } else {
        fx_fields(ps)
    }
};

def fx_fields(ps: [str]) -> Fx {
    { g: ps[0] == "1", p: num_of(ps[1]), r: num_of(ps[2]), a: ps[3] == "1", cp: num_of(ps[4]), why: ps[5] }
};

// A frame object lives only until its declaring block releases its slots.
// Admit non-tail literal declarations, then revoke the proof on any use
// that can expose the object itself. Reading a field/element can expose
// its contents, which keep their own independent storage. Renamed names
// are unique. The emitter supplies the complete set of captured bindings.
def frame_walk(n: Node, candidates: {str => bool}) -> void {
    let k = n.k;
    if k == K.func { return }
    if k == K.block {
        let stmts = (n as Block).stmts;
        for i in 0..len(stmts) {
            let s = stmts[i];
            if s.k == K.decl && i + 1 < len(stmts) {
                let d = s as Decl;
                if d.v.k == K.rec || d.v.k == K.array || d.v.k == K.arrrep || d.v.k == K.func {
                    candidates[d.name] = true
                }
            }
            self(s, candidates)
        }
        return
    }
    if k == K.id {
        let name = (n as Leaf).v;
        if name in candidates { candidates[name] = false }
        return
    }
    if k == K.assign {
        let name = (n as Assign).name;
        if name in candidates { candidates[name] = false }
    }
    if k == K.addr {
        // &a[i] and &r.field borrow storage, unlike ordinary reads.
        let e = (n as Wrap).e;
        if e.k == K.index || e.k == K.dot {
            node_each_child(e, (child: Node) => frame_walk(child, candidates));
            return
        }
    } else if k == K.dot {
        let d = n as Dot;
        if d.obj.k == K.id && d.key != "ptr" { return }
    } else if k == K.dotassign {
        let d = n as DotAssign;
        if d.obj.k == K.id { self(d.v, candidates); return }
    } else if k == K.index {
        let a = n as Index;
        if a.arr.k == K.id { self(a.idx, candidates); return }
    } else if k == K.idxassign {
        let a = n as IdxAssign;
        if a.arr.k == K.id { self(a.idx, candidates); self(a.v, candidates); return }
    } else if k == K.call {
        let c = n as Call;
        if c.callee.k == K.id {
            // Calling a closure does not publish its record.
            if (c.callee as Leaf).v == "len" && len(c.args) == 1 && c.args[0].k == K.id { return }
        } else if c.callee.k == K.dot {
            // A method may resize or retain its receiver. Visit it once,
            // even for a long chain of method calls.
            self((c.callee as Dot).obj, candidates)
        } else { self(c.callee, candidates) }
        for arg in c.args { self(arg, candidates) }
        return
    }
    node_each_child(n, (child: Node) => frame_walk(child, candidates))
}

def frame_locals(body: Node, captured: [str]) -> {str => bool} {
    let candidates: {str => bool} = {};
    frame_walk(body, candidates);
    for name in captured { if name in candidates { candidates[name] = false } }
    candidates
}

export { esc_finish_tree, direct_option, esc_captured, esc_rebound, esc_find_caps, esc_keeps, esc_owned, esc_undo, FX_VERSION, extend_slice, auto_is, no_jump, frame_locals, esc_unit, esc_export, esc_wrapped, esc_callback, esc_functions, esc_process_region, conversion_alloc, numeric_runtime, fx_encode, fx_decode,
    EscapeStep, EDef, Fx, fx_of_def, fx_fields, esc_edits };
