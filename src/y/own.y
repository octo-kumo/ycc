// own.y -- which strings the program frees itself, without a collector.
//
// Runs on a whole program that lifetime.y could not prove (native.y), before
// the regions are placed again. It rewrites the tree so that a string kept past
// the loop iteration that made it has exactly one owner, and the owner's next
// change frees it:
//
//   owner       a `str` variable declared outside any loop that is given new
//               strings. `$own$x` beside it holds what to free, or nothing while
//               x holds a literal.
//   class       the arrays of strings one name may stand for (joined over every
//               assignment, argument and result). A class nothing is ever taken
//               out of only grows: its strings live as long as it does. One with
//               a pop, shift, remove or element write frees what leaves it.
//
// What an owner or a class of the program's own arrays holds is always a block
// outside every region (`str$hold`), so the rest of an iteration can be one
// region: its temporaries go when it ends.
//
// A string an owner may free is only ever BORROWED by anything else. `loans`
// says which owners a value may belong to, `drops` which owners a piece of code
// may free from. Where a borrowed value could still be in use when its owner
// frees it, the borrower gets a copy (`str$dup`); a place this pass does not
// know is such a place. Refusing to follow something therefore costs a copy or
// the proof, never a dangling string. A node kind it has no rule for turns the
// whole pass off (follows).
//
// Copies serve borrowers, not owners. Storing one string with two owners of
// which one lets go of it is an error (give): neither could free it. An owner
// that is given a new string next has handed its old one over, and that is fine.
import tags from "./tags.y";
import facts from "./checked.y";
import parser from "./parser.y";
import types from "./types.y";
import graph from "./scc.y";
import escape from "./escape.y";

type Cells = {long => bool};
const ANY = -1;             // among drops: code this pass cannot see
const CLASS = 1048576;      // a class's cell; a variable's is its index

type OVar = { name: str, fn: long, top: bool, param: bool, loop: bool, isstr: bool, cls: long, odd: bool, has_set: bool, defs: [Node], sets: [Node],
    open: bool, own: bool, reads: bool, loans: Cells, live: Cells, busy: bool };
type OFn = { name: str, func: Func?, params: [long], rets: [Node], cls: long, value: bool, asm: bool, void_: bool, isstr: bool, visits: long,
    drops: Cells, loans: Cells, ends: Cells, gives: [[long]] };
type OSite = { from: long, to: long, loop: bool };
type OClass = { up: long, name: str, drops: bool, shared: bool, bad: bool, made: [OMade], stop: bool };
type OMade = { fn: long, loop: bool };
type Given = { cell: long, line: long, col: long, when: long };
// `ids`: which string each variable holds; `given`: the strings stored so far.
type Flow = { ids: {str => long}, given: {long => Given} };
// Two paths met at `when`, and the string is `a` or `b`.
type Either = { a: long, b: long, when: long };
let eithers: {long => Either} = {};

let cu = facts.checked_empty();
let vars: [OVar] = [];
let var_ix: {str => long} = {};
let fns: [OFn] = [];
let fn_ix: {str => long} = {};
let sites: [OSite] = [];
let classes: [OClass] = [];
let cur = 0;
let loops = 0;
let inner = 0;              // inside a region the program or escape.y placed
let threads = false;
let strange = false;        // something here has no rule
let wild = false;           // a function value reached another unit, which may call it
let temps: {str => Cells} = {}; // the owners a name the rewrite made borrows from
let uid = 0;
let body_eid = -1;          // the block that opens the function being rewritten
let own_errs: [Diag] = [];
// Allocations with an owner, by expression: lifetime.y counts none of them.
let owned: {long => bool} = {};
// Growing assignments whose element escape.y may hand out of a region.
let lends: {long => bool} = {};
// Whether the last run changed the tree. It does not when it gives up.
let rewrote = false;

def tstr_() -> Type { { k: K.tstr } }
def tvoid_() -> Type { { k: K.tvoid } }
def type_of(n: Node) -> Type { types.unfold(facts.checked_type(cu, n)) }
def is_str(n: Node) -> bool { type_of(n).k == K.tstr }
def strs(t0: Type) -> bool {
    let t = types.unfold(t0);
    t.k == K.tarr && types.unfold((t as TOf).of).k == K.tstr
}
// An array of strings, or the literal that starts one: `[]` has no element type.
def is_strs(n: Node) -> bool { n.k == K.array ? len((n as ArrLit).elems) == 0 || strs(type_of(n)) : strs(type_of(n)) }
def shown(name: str) -> str { let i = index_of(name, "$"); i < 0 ? name : name[:i] }

// Intrinsics that only read a string, or give it back.
const READERS = ["print", "println", "eprint", "eprintln", "len", "ord", "byte_at", "index_of", "last_index_of", "trim", "join", "#fmt",
    "is_some", "chr", "exit", "min", "max", "mod", "abs"];

// A new string, a literal, or one that a record, a pointer or an error holds:
// what goes into those is a copy already.
const FRESH = [K.str, K.bin, K.slice, K.dot, K.deref, K.un, K.dotassign, K.store, K.ret, K.kw_break, K.kw_continue];

def none_() -> Cells { {} }
def add_all(into: Cells, from: Cells) -> bool {
    let grew = false;
    for c in from { if !(c in into) { into[c] = true; grew = true } }
    grew
}
def cell_set(c: long) -> Cells { let out: Cells = {}; out[c] = true; out }
def meet(loans: Cells, drops: Cells) -> bool {
    if len(loans) == 0 || len(drops) == 0 { return false }
    if ANY in drops || ANY in loans { return true }
    for c in loans { if c in drops { return true } }
    false
}

// ── the arrays' classes ─────────────────────────────────────────────────

// Class 0 stands for every array this pass cannot name.
def class_new(name: str) -> long {
    classes += { up: len(classes), name: name, drops: false, shared: false, bad: false, made: [], stop: false };
    len(classes) - 1
}
def root(c: long) -> long {
    let i = c;
    while classes[i].up != i { i = classes[i].up }
    i
}
def unite(a: long, b: long) -> void {
    let x = root(a);
    let y = root(b);
    if x == y { return }
    if y == 0 { y = x; x = 0 }
    let into = classes[x];
    let from = classes[y];
    from.up = x;
    if from.drops { into.drops = true }
    if from.shared { into.shared = true }
    if from.bad { into.bad = true }
    into.made += from.made
    if into.name == "" { into.name = from.name }
}
def is_id(n: Node) -> bool { n.k == K.id }
def id_of(n: Node) -> str { n.k == K.id ? (n as Leaf).v : "" }
def var_of(n: Node) -> long { n.k == K.id ? (var_ix[(n as Leaf).v] ?? -1) : -1 }

// The class of an array named directly; -1 for any other expression, and for a
// parameter that only reads: that one may stand for arrays of any class.
def arr_id(n: Node) -> long {
    let v = var_of(n);
    v >= 0 && vars[v].cls >= 0 && !vars[v].reads ? root(vars[v].cls) : -1
}
def reader(n: Node) -> bool { let v = var_of(n); v >= 0 && vars[v].reads }

// The classes whose strings an array read here may hold; none for an array
// this pass does not follow, whose strings nobody frees.
def holds(n: Node) -> [long] {
    let out: [long] = [];
    holds_in(n, out);
    out
}
def holds_in(n: Node, out: [long]) -> void {
    if arr_id(n) >= 0 { if !(arr_id(n) in out) { out += arr_id(n) }; return }
    let v = var_of(n);
    if !reader(n) || vars[v].busy { return }
    vars[v].busy = true;
    for e in vars[v].defs { holds_in(e, out) }
    vars[v].busy = false
}
// Every array read here may be is one that keeps its strings for good.
def all_permanent(n: Node) -> bool {
    if arr_id(n) >= 0 { return permanent(arr_id(n)) }
    if !reader(n) { return false }
    let v = vars[var_of(n)];
    // a recursive call passes on what the first was given
    if v.busy { return true }
    if v.open || len(v.defs) == 0 { return false }
    v.busy = true;
    let all = true;
    for e in v.defs { if !all_permanent(e) { all = false } }
    v.busy = false;
    all
}

// A function used as more than what a call names: anybody may call it, with
// arrays and strings of any origin, and use what it returns.
def find_values(n: Node) -> void {
    let k = n.k;
    if k == K.id {
        let name = (n as Leaf).v;
        let f = name == "self" ? cur : (fn_ix[name] ?? -1);
        if f > 0 { fns[f].value = true }
        return
    }
    if k == K.call && (n as Call).callee.k == K.id { for a in (n as Call).args { find_values(a) }; return }
    let was = cur;
    if k == K.decl && is_def(n as Decl) { cur = fn_ix[(n as Decl).name]!; node_each_child((n as Decl).v, find_values) }
    else if k == K.func { cur = fn_ix["$lambda" + n.eid as str]!; node_each_child(n, find_values) }
    else { node_each_child(n, find_values) }
    cur = was
}

def fn_body(f: OFn) -> Node {
    let func = f.func!;
    facts.open_func(cu, func);
    func.body
}

// A parameter no code grows, changes, keeps or returns. A parameter it
// is passed on to must also be read-only.
def reads_only() -> void {
    for f in fns { if !f.asm && !f.value { for p in f.params { if vars[p].cls >= 0 { vars[p].reads = true } } } }
    let again = true;
    while again {
        again = false;
        for f in fns {
            if f.asm || f.value || len(f.params) == 0 { continue }
            only(fn_body(f), (p: long) => { if vars[p].reads { vars[p].reads = false; again = true } })
        }
    }
}
// Calls `no` for each parameter used as more than something to read.
def only(n: Node, no: (long) -> void) -> void {
    let k = n.k;
    if k == K.id { if reader(n) { no(var_of(n)) }; return }
    if k == K.assign { let v = var_ix[(n as Assign).name] ?? -1; if v >= 0 && vars[v].reads { no(v) } }
    if k == K.dot && (n as Dot).key == "length" && reader((n as Dot).obj) { return }
    if k == K.index && reader((n as Index).arr) { only((n as Index).idx, no); return }
    if k == K.kw_foreach && reader((n as Foreach).iter) { only((n as Foreach).body, no); return }
    if k == K.bin && (n as Bin).op == "in" && reader((n as Bin).r) { only((n as Bin).l, no); return }
    if k == K.call {
        let c = n as Call;
        let f = c.callee.k == K.id ? (fn_ix[(c.callee as Leaf).v] ?? -1) : -1;
        for i in 0..len(c.args) {
            let a = c.args[i];
            let fine = reader(a) && (f < 0 ? id_of(c.callee) == "len" || id_of(c.callee) == "join" : !fns[f].asm && i < len(fns[f].params) && vars[fns[f].params[i]].reads);
            if !fine { only(a, no) }
        }
        if c.callee.k != K.id { only(c.callee, no) }
        return
    }
    node_each_child(n, (e: Node) => only(e, no))
}

// The value of `n`, an array of strings, may now be one of class `c`.
def flow(n: Node, c: long) -> void {
    let v = arr_id(n);
    if v >= 0 { unite(v, c); return }
    if n.k == K.array {
        classes[root(c)].made += { fn: cur, loop: loops > 0 || inner > 0 };
        for e in (n as ArrLit).elems { look(e) }
    } else if n.k == K.kw_if && (n as If).has_else {
        let f = n as If;
        look(f.cond);
        flow(f.then, c);
        flow(f.els, c)
    } else if n.k == K.block && len((n as Block).stmts) > 0 {
        let b = n as Block;
        let at = len(b.stmts) - 1;
        look_block(b, at);
        flow(b.stmts[at], c)
    } else if n.k == K.call && fn_of(n as Call) >= 0 && fns[fn_of(n as Call)].cls >= 0 {
        unite(fns[fn_of(n as Call)].cls, c);
        look_call(n as Call)
    } else {
        unite(0, c);
        look(n)
    }
}

// ── 1. what the program has ──────────────────────────────────────────────

// A `let` that holds a function literal can be given another.
def is_def(d: Decl) -> bool { d.v.k == K.func && d.kind == "def" }

def fn_of(c: Call) -> long {
    let name = id_of(c.callee);
    if name == "self" && cur > 0 { return cur }
    name == "" ? -1 : (fn_ix[name] ?? -1)
}

def var_new(name: str, t: Type, top: bool, param: bool) -> long {
    let i = len(vars);
    let arr = strs(t);
    vars += { name: name, fn: cur, top: top, param: param, loop: loops > 0 || inner > 0, isstr: types.unfold(t).k == K.tstr, cls: arr ? class_new(name) : -1,
        odd: false, has_set: false, defs: [], sets: [], open: false, own: false, reads: false, loans: none_(), live: cell_set(ANY), busy: false };
    var_ix[name] = i;
    i
}

def fn_new(name: str, func: Func, lambda: bool) -> long {
    let t = types.unfold(func.ret);
    if t.k == K.tnone || t.k == K.tinfer || t.k == K.tunk { t = types.unfold(facts.checked_ret(cu, func)) }
    let i = len(fns);
    fns += { name: name, func: some(func), params: [], rets: [], cls: strs(t) ? class_new("") : -1, value: lambda, asm: len(func.label) > 0,
        void_: t.k == K.tvoid, isstr: t.k == K.tstr, visits: 0, drops: none_(), loans: none_(), ends: none_(), gives: [] };
    if name != "" { fn_ix[name] = i }
    i
}

def declare_fn(name: str, func: Func, lambda: bool) -> void {
    let i = fn_new(name, func, lambda);
    let was = cur;
    let wl = loops;
    let wi = inner;
    cur = i;
    loops = 0;
    inner = 0;
    for p in 0..len(func.params) {
        fns[i].params += var_new(func.params[p], func.ptypes[p], false, true);
        fns[i].gives += [[]]
    }
    if len(func.label) == 0 { declare(func.body, false) }
    cur = was;
    loops = wl;
    inner = wi
}

// Every binding and function first: a def may use a global declared below it.
def declare(n: Node, top: bool) -> void {
    let k = n.k;
    if k == K.decl {
        let d = n as Decl;
        if is_def(d) { declare_fn(d.name, d.v as Func, false); return }
        declare(d.v, false);
        let t = d.typ;
        if t.k == K.tnone || t.k == K.tinfer { t = types.bind_type(d.name) }
        if t.k == K.tnone { t = facts.checked_type(cu, d.v) }
        var_new(d.name, t, top, false)
    } else if k == K.func {
        declare_fn("$lambda" + n.eid as str, n as Func, true)
    } else if k == K.kw_foreach {
        let f = n as Foreach;
        declare(f.iter, false);
        loops += 1;
        let t = type_of(f.iter);
        let e: Type = { k: K.tunk };
        if t.k == K.tarr { e = (t as TOf).of }
        if t.k == K.tmap { e = (t as TMap).key }
        if t.k == K.tset { e = (t as TOf).of }
        var_new(f.name, e, false, false);
        declare(f.body, false);
        loops -= 1
    } else if k == K.kw_while || k == K.kw_for || k == K.forrange {
        if k == K.kw_for { declare((n as For).init, false) }
        loops += 1;
        if k == K.kw_for { let f = n as For; declare(f.cond, false); declare(f.step, false); declare(f.body, false) }
        else { node_each_child(n, (c: Node) => declare(c, false)) }
        loops -= 1
    } else if k == K.call && region_name(n as Call) {
        inner += 1;
        for a in (n as Call).args { declare(a, false) }
        inner -= 1
    } else { node_each_child(n, (c: Node) => declare(c, false)) }
}

def region_name(c: Call) -> bool { id_of(c.callee) in ["region$", "region$auto", "heap$"] }

// ── 2. how it uses them ──────────────────────────────────────────────────

def look_all(ns: [Node]) -> void { for n in ns { look(n) } }

def look_block(b: Block, upto: long) -> void {
    for i in 0..upto {
        let s = b.stmts[i];
        if s.k == K.decl { look_decl(s as Decl, true) } else { look_stmt(s) }
    }
}

// A statement: nobody takes its value, so `a += s` hands `a` to no one.
def look_stmt(n: Node) -> void {
    let k = n.k;
    if k == K.block { look_block(n as Block, len((n as Block).stmts)) }
    else if k == K.kw_if {
        let f = n as If;
        look(f.cond);
        look_stmt(f.then);
        if f.has_else { look_stmt(f.els) }
    } else if k == K.assign { look_assign(n as Assign) }
    else if k == K.opassign { look_op(n as OpAssign) }
    else if k == K.call { look_call(n as Call) }
    else { look(n) }
}

// Only the value paths used by immortal, holds and loans survive this
// body. In particular a function's return is not its entire statement list.
// Never retain a node from the reusable checked-body reader.
def value_path(n: Node) -> Node {
    if !len(cu.store.cold) { return n }
    if n.k == K.block {
        let xs = (n as Block).stmts;
        let tail: [Node] = [];
        if len(xs) { tail += value_path(xs[len(xs) - 1]) }
        return { ...(n as Block), stmts: tail }
    }
    if n.k == K.id { return { ...(n as Leaf) } }
    if n.k in [K.index, K.kw_if, K.assign, K.opassign, K.idxassign, K.cast, K.convert,
            K.narrow, K.matchend, K.call, K.dot] {
        return node_map_children(n, value_path)
    }
    // Other kinds contribute only their tag and checked type.
    { k: n.k, line: n.line, col: n.col, eid: n.eid }
}

def definition(v: OVar, n: Node, set: bool) -> void {
    if set { v.has_set = true }
    if !v.isstr && !v.reads { return }
    let path = value_path(n);
    v.defs += path;
    if set { v.sets += path }
}

def look_assign(a: Assign) -> void {
    let v = var_ix[a.name] ?? -1;
    if v < 0 { look(a.v); return }
    definition(vars[v], a.v, true);
    if outside(v) { vars[v].odd = true }
    if vars[v].cls >= 0 {
        if is_strs(a.v) { flow(a.v, vars[v].cls) } else { unite(0, vars[v].cls); look(a.v) }
    } else { look(a.v) }
}

def look_decl(d: Decl, plain: bool) -> void {
    if is_def(d) { look_fn(fn_ix[d.name]!, d.v as Func); return }
    let v = var_ix[d.name]!;
    definition(vars[v], d.v, false);
    if !plain || d.kind == "callback" { vars[v].odd = true }
    if vars[v].cls >= 0 && is_strs(d.v) { flow(d.v, vars[v].cls) }
    else { if vars[v].cls >= 0 { unite(0, vars[v].cls) }; look(d.v) }
}

def look_fn(i: long, func: Func) -> void {
    let was = cur;
    let wl = loops;
    let wi = inner;
    cur = i;
    loops = 0;
    inner = 0;
    look_all(func.defs);
    for p in 0..len(fns[i].params) {
        let c = vars[fns[i].params[p]].cls;
        if c >= 0 && (fns[i].value || (p < len(func.defs) && func.defs[p].k != K.void)) { unite(0, c) }
    }
    if fns[i].value && fns[i].cls >= 0 { unite(0, fns[i].cls) }
    if len(func.label) == 0 {
        if fns[i].void_ { look_stmt(func.body) } else { look_ret(func.body) }
    } else { for p in fns[i].params { if vars[p].cls >= 0 { unite(0, vars[p].cls) } } }
    cur = was;
    loops = wl;
    inner = wi
}

def look_ret(e: Node) -> void {
    if fns[cur].isstr { fns[cur].rets += value_path(e) }
    if fns[cur].cls < 0 { look(e) } else if is_strs(e) { flow(e, fns[cur].cls) } else { unite(0, fns[cur].cls); look(e) }
}

// Kinds the rewrite may leave as they are, once it has seen to their parts.
const PLAIN = [K.kw_if, K.rectest, K.str, K.bstr, K.num, K.bignum, K.char, K.bool, K.void, K.kw_break, K.kw_continue, K.dot, K.cast, K.convert, K.narrow, K.un, K.bin, K.array,
    K.arrrep, K.rec, K.map, K.setlit, K.dotassign, K.store, K.matchend, K.deref, K.typedef];

// `defer f(x)` takes its values now and runs at the end of the scope, so what
// it does to an array is no store or removal this pass can rewrite in place.
def look_defer(e: Node) -> void {
    if e.k != K.call { if e.k == K.block { look_stmt(e) } else { strange = true }; return }
    let c = e as Call;
    if c.callee.k == K.id && !(id_of(c.callee) in ["push", "prepend"]) && !region_name(c) { look_call(c) }
    else { node_each_child(e, look) }
}

def outside(v: long) -> bool { !vars[v].top && vars[v].fn != cur }

// An array read where only its elements or length are wanted.
def look_arr(n: Node) -> void { if arr_id(n) < 0 && !reader(n) { look(n) } else { seen(n) } }
def seen(n: Node) -> void { let v = var_of(n); if v >= 0 && outside(v) { vars[v].odd = true } }

def look_loop(ns: [Node]) -> void {
    loops += 1;
    for n in ns { look_stmt(n) }
    loops -= 1
}

def look(n: Node) -> void {
    let k = n.k;
    if k == K.id {
        let v = var_of(n);
        if v >= 0 {
            seen(n);
            // An array where nothing below expects one: anybody's from here on.
            if vars[v].cls >= 0 && !vars[v].reads { unite(0, vars[v].cls) }
        }
    } else if k == K.decl { look_decl(n as Decl, false) }
    else if k == K.func { look_fn(fn_ix["$lambda" + n.eid as str]!, n as Func) }
    else if k == K.block {
        let b = n as Block;
        let last = len(b.stmts) - 1;
        if last < 0 { return }
        look_block(b, last);
        if b.stmts[last].k == K.decl { look_decl(b.stmts[last] as Decl, true) } else { look(b.stmts[last]) }
    } else if k == K.ret { look_ret((n as Wrap).e) }
    else if k == K.assign {
        look_assign(n as Assign);
        let v = var_ix[(n as Assign).name] ?? -1;
        if v >= 0 && vars[v].cls >= 0 { unite(0, vars[v].cls) }
    } else if k == K.opassign {
        look_op(n as OpAssign);
        if arr_id((n as OpAssign).tgt) >= 0 { unite(0, arr_id((n as OpAssign).tgt)) }
    } else if k == K.incdec || k == K.addr {
        let e = k == K.addr ? (n as Wrap).e : (n as IncDec).tgt;
        let v = var_of(e);
        if v >= 0 { vars[v].odd = true }
        if e.k == K.index && arr_id((e as Index).arr) >= 0 { unite(0, arr_id((e as Index).arr)) }
        look(e)
    } else if k == K.dot && (n as Dot).key == "length" { look_arr((n as Dot).obj) }
    else if k == K.index {
        let x = n as Index;
        look_arr(x.arr);
        look(x.idx)
    } else if k == K.idxassign {
        let x = n as IdxAssign;
        let c = arr_id(x.arr);
        if c >= 0 { classes[c].drops = true; seen(x.arr) } else { if strs(type_of(x.arr)) { classes[0].drops = true }; look(x.arr) }
        look(x.idx);
        look(x.v)
    } else if k == K.sliceassign {
        if strs(type_of((n as SliceAssign).arr)) { classes[0].drops = true }
        node_each_child(n, look)
    } else if k == K.slice || (k == K.bin && (n as Bin).op == "+") {
        // a new array of the same strings
        node_each_child(n, (e: Node) => { if arr_id(e) >= 0 { classes[arr_id(e)].shared = true; seen(e) } else { look(e) } })
    } else if k == K.cast && is_str(n) { look_arr((n as Narrow).e) }
    else if k == K.bin && (n as Bin).op == "in" {
        look((n as Bin).l);
        look_arr((n as Bin).r)
    } else if k == K.kw_foreach {
        let f = n as Foreach;
        look_arr(f.iter);
        let e = vars[var_ix[f.name]!];
        definition(e, f.iter, false);
        // a row of an array of arrays
        if e.cls >= 0 { unite(0, e.cls) }
        look_loop([f.body])
    } else if k == K.kw_while || k == K.forrange {
        if k == K.forrange { look((n as ForRange).lo); look((n as ForRange).hi); look_loop([(n as ForRange).body]) }
        else { look_loop([(n as While).cond, (n as While).body]) }
    } else if k == K.kw_for {
        look((n as For).init);
        look_loop([(n as For).cond, (n as For).step, (n as For).body])
    } else if k == K.call {
        let c = n as Call;
        look_call(c);
        // An array this returns, or gives back after growing it, is a value now.
        if !strs(type_of(n)) { return }
        if fn_of(c) >= 0 && fns[fn_of(c)].cls >= 0 { unite(0, fns[fn_of(c)].cls) }
        if c.callee.k == K.dot && arr_id((c.callee as Dot).obj) >= 0 { unite(0, arr_id((c.callee as Dot).obj)) }
        for a in c.args { if fn_of(c) < 0 && arr_id(a) >= 0 { unite(0, arr_id(a)) } }
    } else if k == K.un && (n as Un).op == "defer" { look_defer((n as Un).e) }
    else {
        if !(k in PLAIN) { strange = true }
        node_each_child(n, look)
    }
}

def look_op(a: OpAssign) -> void {
    let v = var_of(a.tgt);
    let c = arr_id(a.tgt);
    if c >= 0 {
        seen(a.tgt);
        if strs(type_of(a.v)) {
            if arr_id(a.v) >= 0 { classes[arr_id(a.v)].shared = true; seen(a.v) } else { look(a.v) }
        } else { look(a.v) }
        if a.op != "+" && a.op != "*" { classes[c].drops = true; classes[c].shared = true }
        return
    }
    if v >= 0 {
        let node: Node = a;
        definition(vars[v], node, true);
        if a.op != "+" || outside(v) { vars[v].odd = true }
    } else { look(a.tgt) }
    look(a.v)
}

def look_call(c: Call) -> void {
    let callee = c.callee;
    if callee.k == K.dot {
        let d = callee as Dot;
        let a = arr_id(d.obj);
        if a < 0 && !strs(type_of(d.obj)) {
            look(d.obj);
            // sep.join(xs)
            if d.key == "join" && is_str(d.obj) { for x in c.args { look_arr(x) } } else { look_all(c.args) }
            return
        }
        let dest = classes[a < 0 ? 0 : a];
        if a < 0 { look(d.obj) } else { seen(d.obj) }
        if d.key in ["push", "enq", "unshift", "insert", "peek"] {}
        else if d.key in ["pop", "shift", "deq"] || (d.key == "remove" && len(c.args) == 1) { dest.drops = true }
        else if d.key == "remove" { dest.drops = true; dest.shared = true }
        else { dest.shared = true }
        look_all(c.args);
        return
    }
    if callee.k != K.id { look(callee); look_all(c.args); return }
    let name = (callee as Leaf).v;
    if region_name(c) { inner += 1; for a in c.args { look_stmt(a) }; inner -= 1; return }
    let f = fn_of(c);
    if f >= 0 {
        let ps = fns[f].params;
        sites += { from: cur, to: f, loop: loops > 0 };
        for i in 0..len(c.args) {
            let e = c.args[i];
            if i >= len(ps) { look(e); continue }
            let p = vars[ps[i]];
            definition(p, e, false);
            if p.reads { look_arr(e) } else if p.cls < 0 { look(e) }
            else if is_strs(e) { flow(e, p.cls) } else { unite(0, p.cls); look(e) }
        }
        return
    }
    if name in ["spawn", "fork"] { threads = true }
    let known = name in var_ix;
    if known { look(callee) }
    let ext = !known && types.bind_kind(name) != "" && types.bind_kind(name) != "intrinsic";
    if ext { for a in c.args { if !inert(type_of(a), 0) { wild = true } } }
    for i in 0..len(c.args) {
        let e = c.args[i];
        let a = arr_id(e);
        if a < 0 { look_arr(e); continue }
        if ext && !escape.esc_keeps(name, i) { seen(e); if !scalar(type_of(c)) { classes[a].shared = true } }
        else if name in ["push", "prepend"] && i == 0 { seen(e) }
        else if name in ["len", "join", "print", "println", "eprint", "eprintln"] { seen(e) }
        else { look(e) }
    }
}

// No value of this type holds a function.
def inert(t0: Type, deep: long) -> bool {
    let t = types.unfold(t0);
    if scalar(t) || t.k in [K.tstr, K.tbigint, K.tnone] { return true }
    if deep > 6 { return false }
    if t.k == K.tarr || t.k == K.tset || t.k == K.topt { return inert((t as TOf).of, deep + 1) }
    if t.k == K.tarrfix { return inert((t as TFix).of, deep + 1) }
    if t.k == K.tmap { return inert((t as TMap).key, deep + 1) && inert((t as TMap).of, deep + 1) }
    if t.k == K.trec { for f in (t as TRec).fields { if !inert(f.typ, deep + 1) { return false } }; return true }
    if t.k == K.tunion { for u in (t as TList).ts { if !inert(u, deep + 1) { return false } }; return true }
    false
}
def scalar(t: Type) -> bool {
    let k = types.unfold(t).k;
    k == K.tlong || k == K.tbool || k == K.tbyte || k == K.tf32 || k == K.tfloat || k == K.tvoid || k == K.tint
}

// ── 3. who can own ───────────────────────────────────────────────────────

// How often each function runs: 1 once, 2 any number of times.
def count_visits() -> void {
    let calls: [[long]] = [];
    let out: [[long]] = [];
    let group: [long] = [];
    for f in fns { let to: [long] = []; let at: [long] = []; calls += to; out += at; group += 0 }
    for i in 0..len(sites) {
        calls[sites[i].from] += sites[i].to;
        out[sites[i].from] += i
    }
    // A call is recursive when both its ends are in one component.
    let components = graph.components(calls);
    for g in 0..len(components) { for f in components[g] { group[f] = g } }
    let todo = [0];
    fns[0].visits = 1;
    for i in 1..len(fns) { if fns[i].value { fns[i].visits = 2; todo += i } }
    while len(todo) > 0 {
        let cur = todo[len(todo) - 1];
        todo.remove(len(todo) - 1);
        for i in out[cur] {
            let s = sites[i];
            let n = s.loop || fns[s.from].visits == 2 || group[s.from] == group[s.to] ? 2 : 1;
            if n > fns[s.to].visits { fns[s.to].visits = n; todo += s.to }
        }
    }
}

// The program's own long-lived arrays: every one that a name of the class may
// be was made once, by code this pass has seen.
def fixed(c: long) -> bool {
    if c == root(0) || classes[c].bad { return false }
    for m in classes[c].made { if m.loop || fns[m.fn].visits != 1 { return false } }
    true
}
def frees(c: long) -> bool { fixed(c) && classes[c].drops && !classes[c].shared && !classes[c].stop }
def tracked(c: long) -> bool { frees(c) || permanent(c) }
def permanent(c: long) -> bool { fixed(c) && !classes[c].drops }

// A string nobody has to free: a literal, or one a permanent class holds.
def immortal(n: Node) -> bool {
    let k = n.k;
    if k == K.str { return true }
    if k == K.kw_if { let f = n as If; return f.has_else && immortal(f.then) && immortal(f.els) }
    if k == K.block { let b = n as Block; return len(b.stmts) > 0 && immortal(b.stmts[len(b.stmts) - 1]) }
    if k == K.index { return all_permanent((n as Index).arr) }
    let i = var_of(n);
    if i < 0 || !vars[i].isstr { return false }
    let v = vars[i];
    if v.own || v.odd || v.open || v.busy || len(v.defs) == 0 { return false }
    v.busy = true;
    let all = true;
    for d in v.defs {
        // a loop variable's definition is what it walks
        if strs(type_of(d)) { if !all_permanent(d) { all = false } }
        else if d.k == K.opassign || !immortal(d) { all = false }
        if !all { break }
    }
    v.busy = false;
    all
}

def choose() -> void {
    for f in fns { if f.value { for p in f.params { vars[p].open = true } } }
    let again = true;
    while again {
        again = false;
        for v in vars {
            if v.own || !v.isstr || v.odd || v.loop { continue }
            for d in v.sets { if d.k == K.opassign || !immortal(d) { v.own = true; again = true; break } }
        }
    }
}

// ── loans and drops ─────────────────────────────────────────────────────

def class_cell(c: long) -> long { CLASS + c }
def letting_go(cell: long) -> bool { cell < CLASS || frees(cell - CLASS) }
def cell_name(cell: long) -> str { shown(cell < CLASS ? vars[cell].name : classes[cell - CLASS].name) }

// The owners the string `n` may belong to.
def loans(n: Node) -> Cells {
    let out: Cells = {};
    loans_in(n, out);
    out
}
def loans_in(n: Node, out: Cells) -> void {
    let k = n.k;
    if k == K.id {
        let i = var_of(n);
        if i < 0 { add_all(out, temps[(n as Leaf).v] ?? none_()); return }
        if vars[i].own { out[i] = true } else if vars[i].isstr { add_all(out, vars[i].loans) }
    } else if k == K.index {
        for a in holds((n as Index).arr) { if frees(a) { out[class_cell(a)] = true } }
    } else if k == K.kw_if { loans_in((n as If).then, out); if (n as If).has_else { loans_in((n as If).els, out) } }
    else if k == K.block { let b = n as Block; if len(b.stmts) > 0 { loans_in(b.stmts[len(b.stmts) - 1], out) } }
    else if k == K.assign {
        let i = var_ix[(n as Assign).name] ?? -1;
        if i >= 0 && vars[i].own { out[i] = true } else { loans_in((n as Assign).v, out) }
    } else if k == K.opassign { loans_in((n as OpAssign).tgt, out) }
    else if k == K.idxassign {
        let a = arr_id((n as IdxAssign).arr);
        if a >= 0 && frees(a) { out[class_cell(a)] = true }
    } else if k == K.cast || k == K.convert || k == K.narrow {
        let e = (n as Narrow).e;
        if is_str(e) { loans_in(e, out) }
    } else if k == K.matchend { loans_in((n as Wrap).e, out) }
    else if k == K.call { loans_call(n as Call, out) }
    else if is_str(n) && !(k in FRESH) { out[ANY] = true }
}
def loans_call(c: Call, out: Cells) -> void {
    if !is_str(c) { return }
    if c.callee.k == K.dot {
        let d = c.callee as Dot;
        // trim, replace and the like may give back the string they were given
        if is_str(d.obj) && d.key != "join" { loans_in(d.obj, out); for a in c.args { if is_str(a) { loans_in(a, out) } } }
        return
    }
    let name = id_of(c.callee);
    let f = fn_of(c);
    if f >= 0 && !fns[f].asm { add_all(out, fns[f].loans); return }
    if name.starts_with("str$") || name == "join" || name == "unwrap" || name in var_ix { return }
    for a in c.args {
        if is_str(a) { loans_in(a, out) }
        else { for h in holds(a) { if frees(h) { out[class_cell(h)] = true } } }
    }
}

// While summarize looks at each body once: the functions it names, whose owners
// are added when they are known.
let naming = false;
let named: [long] = [];
def drops_of(f: long, out: Cells) -> void { if naming { named += f } else { add_all(out, fns[f].drops) } }

// The owners code may free from.
def drops(n: Node) -> Cells {
    let out: Cells = {};
    drops_in(n, out);
    out
}
def drops_in(n: Node, out: Cells) -> void {
    let k = n.k;
    if k == K.assign {
        let i = var_ix[(n as Assign).name] ?? -1;
        if i >= 0 && vars[i].own { out[i] = true }
    } else if k == K.opassign {
        let i = var_of((n as OpAssign).tgt);
        if i >= 0 && vars[i].own { out[i] = true }
    } else if k == K.idxassign {
        let a = arr_id((n as IdxAssign).arr);
        if a >= 0 && frees(a) { out[class_cell(a)] = true }
    } else if k == K.id {
        let f = fn_ix[(n as Leaf).v] ?? -1;
        if f >= 0 { drops_of(f, out) }
    } else if k == K.call {
        let c = n as Call;
        if c.callee.k == K.dot {
            let d = c.callee as Dot;
            let a = arr_id(d.obj);
            if a >= 0 && frees(a) && d.key in ["pop", "shift", "deq", "remove"] { out[class_cell(a)] = true }
            let t = type_of(d.obj).k;
            if t != K.tstr && t != K.tarr && t != K.tarrfix { out[ANY] = true }
        } else if c.callee.k != K.id || id_of(c.callee) in var_ix { out[ANY] = true }
        else if id_of(c.callee) == "self" { drops_of(cur, out) }
        if fn_of(c) < 0 && !region_name(c) {
            let kind = types.bind_kind(id_of(c.callee));
            if wild && kind != "" && kind != "intrinsic" { out[ANY] = true }
            // a function this cannot name, called by whoever is given it
            for a in c.args { if a.k != K.func && !(id_of(a) in fn_ix) && !inert(type_of(a), 0) { out[ANY] = true } }
        }
    }
    node_each_child(n, (e: Node) => drops_in(e, out))
}

def summarize() -> void {
    for f in fns { f.drops = none_(); f.loans = none_() }
    for v in vars { v.loans = none_() }
    let uses: [[long]] = [];
    naming = true;
    for i in 0..len(fns) {
        named = [];
        cur = i;
        if i > 0 && !fns[i].asm { fns[i].drops = drops(fn_body(fns[i])) }
        uses += named
    }
    naming = false;
    cur = 0;
    let again = true;
    while again {
        again = false;
        for i in 0..len(fns) { for f in uses[i] { if add_all(fns[i].drops, fns[f].drops) { again = true } } }
    }
    again = true;
    while again {
        again = false;
        for v in vars {
            if !v.isstr || v.own { continue }
            for d in v.defs {
                if arr_id(d) >= 0 || reader(d) { for h in holds(d) { if frees(h) && !(class_cell(h) in v.loans) { v.loans[class_cell(h)] = true; again = true } } }
                else if is_str(d) && d.k != K.opassign && add_all(v.loans, loans(d)) { again = true }
            }
        }
        for f in fns { if f.isstr { for r in f.rets { if is_str(r) && add_all(f.loans, loans(r)) { again = true } } } }
    }
}

// What a function frees on its way out, after it has worked out its value: its
// own owners, and what its deferred code frees.
def way_out() -> void {
    for i in 0..len(fns) {
        let f = fns[i];
        cur = i;
        f.ends = none_();
        if f.asm || f.func == none { continue }
        deferred_in(fn_body(f), f.ends)
    }
    for v in 0..len(vars) {
        let item = vars[v];
        if item.fn > 0 && item.own && !item.top { fns[item.fn].ends[v] = true }
    }
    cur = 0
}
def deferred_in(n: Node, out: Cells) -> void {
    if n.k == K.func { return }
    if n.k == K.un && (n as Un).op == "defer" { drops_in((n as Un).e, out); return }
    node_each_child(n, (e: Node) => deferred_in(e, out))
}

// Walking a class while something is taken out of it, or with a closure that
// may outlive the round: the loop variable would be a borrowed string with no
// place to copy it. Leave such a class alone.
def walks(n: Node) -> bool {
    let hit = false;
    if n.k == K.kw_foreach {
        let f = n as Foreach;
        if vars[var_ix[f.name]!].odd { for a in holds(f.iter) { if frees(a) { classes[a].stop = true; hit = true } } }
        for a in holds(f.iter) { if frees(a) && meet(cell_set(class_cell(a)), drops(f.body)) { classes[a].stop = true; hit = true } }
    }
    node_each_child(n, (c: Node) => { if walks(c) { hit = true } });
    hit
}

// ── 4. one string, one owner ─────────────────────────────────────────────

def holder_of(c: long) -> long { tracked(c) ? class_cell(c) : -1 }

def two(cell: long, first: long, at: Node, where: Given?) -> void { two_at(cell, first, at.line, at.col, where, "") }
def two_at(cell: long, first: long, line: long, col: long, where: Given?, more: str) -> void {
    let a = cell_name(first);
    let b = cell_name(cell);
    let msg = "lifetime: this string would have two owners\n  '" + a + "' already holds it";
    if where != none { msg += ", from " + shown_line(where!) }
    msg += (letting_go(cell) ? "; '" + b + "' would free it" : ", and frees it; '" + b + "' would keep it") + more;
    msg += "\nhelp: store a copy with s[:], or compile without --gc=never";
    for e in own_errs { if e.line == line && e.col == col { return } }
    own_errs += err_at(msg, line, col, "Y103")
}

// An owner may hand its string to another as its last act before it is given a
// new one (`out.push(cur); cur = ""`). Used in between, both hold it.
def used_again(st: Flow, i: long, more: str) -> void {
    if i < 0 || !vars[i].own { return }
    let id = st.ids[vars[i].name] ?? -1;
    if id < 0 { return }
    let seen: Cells = {};
    let found = given_as(st, id, seen);
    if found == none { return }
    let g = found!;
    if g.cell != i { two_at(g.cell, i, g.line, g.col, none, more) }
}
// What the program's other code may do with a top-level owner comes after `ret`.
def left(st: Flow) -> void {
    if cur == 0 { return }
    for name in st.ids { let i = var_ix[name] ?? -1; if i >= 0 && vars[i].fn != cur { used_again(st, i, ", and '" + shown(name) + "' still has it when the function returns") } }
}
// The owners each function reads, itself or through the functions it calls.
let reads_of: {long => Cells} = {};
def read_owners() -> void {
    reads_of = {};
    let uses: [[long]] = [];
    for i in 0..len(fns) {
        let out: Cells = {};
        named = [];
        if i > 0 && !fns[i].asm { reads_walk(fn_body(fns[i]), out) }
        reads_of[i] = out;
        uses += named
    }
    let again = true;
    while again {
        again = false;
        for i in 0..len(fns) { for f in uses[i] { if add_all(reads_of[i]!, reads_of[f]!) { again = true } } }
    }
}
// Its own reads into `out`, the functions it calls into `named`.
def reads_walk(n: Node, out: Cells) -> void {
    if n.k == K.id { let i = var_of(n); if i >= 0 && vars[i].own { out[i] = true }; return }
    if n.k == K.call { let f = fn_of(n as Call); if f >= 0 { named += f } }
    node_each_child(n, (e: Node) => reads_walk(e, out))
}
let own_origin: Origin? = none;
def shown_line(g: Given) -> str { origin_at(own_origin!, g.line, false) + ":" + g.col as str }

// `e` is stored with the owner `cell`.
def give(st: Flow, e: Node, cell: long) -> void {
    if cell < 0 { return }
    if e.k == K.kw_if { give(st, (e as If).then, cell); if (e as If).has_else { give(st, (e as If).els, cell) }; return }
    if e.k == K.block { let b = e as Block; if len(b.stmts) > 0 { give(st, b.stmts[len(b.stmts) - 1], cell) }; return }
    if immortal(e) {
        // a permanent class's string in one that frees what leaves it
        let from = held_by(e);
        if from >= 0 && cell >= CLASS && letting_go(cell) { two(cell, from, e, none) }
        return
    }
    let i = var_of(e);
    if e.k == K.index || (i >= 0 && !vars[i].own) {
        for c in loans(e) { if c >= CLASS { two(cell, c, e, none); return } }
    }
    if i < 0 || !vars[i].isstr || i == cell { return }
    let id = st.ids[vars[i].name] ?? -1;
    if id < 0 { id = uid; uid += 1; st.ids[vars[i].name] = id }
    let seen: Cells = {};
    let found = given_as(st, id, seen);
    if found != none {
        let g = found!;
        // a variable given its own string again holds it once
        if (letting_go(cell) || letting_go(g.cell)) && !(cell == g.cell && cell < CLASS) { two(cell, g.cell, e, some(g)) }
    } else { uid += 1; let marked: Cells = {}; mark(st, id, { cell: cell, line: e.line, col: e.col, when: uid }, marked) }
}
// Where the string `id`, or one it may be, was stored; what a path stored
// before it met this one says nothing about the string that came the other way.
// The bound only costs the message: a string not known to be stored is copied.
def given_as(st: Flow, id: long, seen: Cells) -> Given? {
    if id in st.given { return some(st.given[id]!) }
    if !(id in eithers) || id in seen || len(seen) > 64 { return none }
    seen[id] = true;
    let e = eithers[id]!;
    for p in [e.a, e.b] { let g = given_as(st, p, seen); if g != none && g!.when > e.when { return g } }
    none
}
def mark(st: Flow, id: long, g: Given, seen: Cells) -> void {
    if id < 0 || id in seen || len(seen) > 64 { return }
    seen[id] = true;
    if !(id in st.given) { st.given[id] = g }
    if id in eithers { let e = eithers[id]!; mark(st, e.a, g, seen); mark(st, e.b, g, seen) }
}
// The permanent class an immortal string is read from, or -1 for a literal.
def held_by(e: Node) -> long {
    if e.k == K.index { return class_cell(holds((e as Index).arr)[0]) }
    let i = var_of(e);
    if i < 0 || vars[i].busy { return -1 }
    vars[i].busy = true;
    let at = -1;
    for d in vars[i].defs {
        if len(holds(d)) > 0 { at = class_cell(holds(d)[0]) } else if d.k != K.opassign && at < 0 { at = held_by(d) }
    }
    vars[i].busy = false;
    at
}

def renew(st: Flow, name: str, from: Node?) -> void {
    let v = var_ix[name] ?? -1;
    // Only strings are ever asked about.
    if v >= 0 && !vars[v].isstr { return }
    let id = -1;
    if from != none { let v = var_of(from!); if v >= 0 { id = st.ids[vars[v].name] ?? -1; if id < 0 { id = uid; uid += 1; st.ids[vars[v].name] = id } } }
    if id < 0 { id = uid; uid += 1 }
    st.ids[name] = id
}
def fork_(st: Flow) -> Flow {
    let ids: {str => long} = {};
    let given: {long => Given} = {};
    for name in st.ids { ids[name] = st.ids[name]! }
    for id in st.given { given[id] = st.given[id]! }
    { ids: ids, given: given }
}
def merge(into: Flow, a: Flow) -> void {
    let new: {long => Given} = {};
    for name in a.ids {
        let x = a.ids[name]!;
        let y = into.ids[name] ?? -1;
        if x == y { continue }
        // either string: given if it was on its own path
        let id = uid;
        uid += 1;
        let sx: Cells = {};
        let sy: Cells = {};
        let g = given_as(a, x, sx);
        if g == none && y >= 0 { g = given_as(into, y, sy) }
        if g != none { new[id] = g! }
        eithers[id] = { a: x, b: y, when: uid };
        into.ids[name] = id
    }
    for id in a.given { if !(id in into.given) { into.given[id] = a.given[id]! } }
    for id in new { into.given[id] = new[id]! }
}

def leaves(n: Node) -> bool {
    if n.k == K.block { let b = n as Block; let i = len(b.stmts) - 1; while i > 0 && b.stmts[i].k == K.void { i -= 1 }; return i >= 0 && leaves(b.stmts[i]) }
    n.k == K.ret || n.k == K.kw_break || n.k == K.kw_continue
}

def give_all(st: Flow, ns: [Node]) -> void { for n in ns { gives(st, n) } }
def give_loop(st: Flow, ns: [Node]) -> void {
    // twice: what one iteration gave away the next may give again
    for i in 0..2 { let s = fork_(st); give_all(s, ns); merge(st, s) }
}
def store_cell(n: Node) -> long { let a = arr_id(n); a < 0 ? -1 : holder_of(a) }

def gives(st: Flow, n: Node) -> void {
    let k = n.k;
    if k == K.func { return }
    if k == K.id { used_again(st, var_of(n), ", and '" + shown((n as Leaf).v) + "' is used again at " + n.line as str + ":" + n.col as str); return }
    if k == K.ret { node_each_child(n, (e: Node) => gives(st, e)); left(st); return }
    if k == K.decl {
        let d = n as Decl;
        gives(st, d.v);
        if !is_def(d) { renew(st, d.name, some(d.v)) }
    } else if k == K.assign {
        let a = n as Assign;
        gives(st, a.v);
        let i = var_ix[a.name] ?? -1;
        if i >= 0 && vars[i].own { give(st, a.v, i) }
        renew(st, a.name, some(a.v));
        // the new owner's string is given once already
        if i >= 0 && vars[i].own { st.ids[a.name] = uid; uid += 1 }
    } else if k == K.opassign {
        let a = n as OpAssign;
        gives(st, a.v);
        if arr_id(a.tgt) >= 0 { if is_str(a.v) { give(st, a.v, store_cell(a.tgt)) } }
        else if a.tgt.k == K.id { gives(st, a.tgt); renew(st, id_of(a.tgt), none) } else { gives(st, a.tgt) }
    } else if k == K.idxassign {
        let a = n as IdxAssign;
        gives(st, a.arr);
        gives(st, a.idx);
        gives(st, a.v);
        if is_str(a.v) { give(st, a.v, store_cell(a.arr)) }
    } else if k == K.kw_if {
        let f = n as If;
        gives(st, f.cond);
        let a = fork_(st);
        gives(a, f.then);
        if f.has_else { gives(st, f.els) }
        if !leaves(f.then) { merge(st, a) }
    } else if k == K.kw_foreach {
        let f = n as Foreach;
        gives(st, f.iter);
        for i in 0..2 { let s = fork_(st); renew(s, f.name, none); gives(s, f.body); merge(st, s) }
    } else if k == K.kw_while || k == K.forrange { give_loop(st, k == K.forrange ? [(n as ForRange).body] : [(n as While).cond, (n as While).body]) }
    else if k == K.kw_for { gives(st, (n as For).init); give_loop(st, [(n as For).cond, (n as For).body, (n as For).step]) }
    else if k == K.call {
        let c = n as Call;
        node_each_child(n, (e: Node) => gives(st, e));
        if c.callee.k == K.dot {
            let d = c.callee as Dot;
            if d.key in ["push", "enq", "unshift", "insert"] && len(c.args) > 0 && is_str(c.args[len(c.args) - 1]) { give(st, c.args[len(c.args) - 1], store_cell(d.obj)) }
            return
        }
        if id_of(c.callee) in ["push", "prepend"] && len(c.args) == 2 && is_str(c.args[1]) { give(st, c.args[1], store_cell(c.args[0])); return }
        let f = fn_of(c);
        if f < 0 { return }
        for i in reads_of[f]! { used_again(st, i, ", and '" + shown(fns[f].name) + "', called at " + n.line as str + ":" + n.col as str + ", uses '" + shown(vars[i].name) + "'") }
        for i in 0..len(c.args) {
            if i < len(fns[f].gives) && is_str(c.args[i]) { for cell in fns[f].gives[i] { give(st, c.args[i], cell) } }
        }
    } else { node_each_child(n, (e: Node) => gives(st, e)) }
}

// What a function stores of its parameters, so that a call is a store too.
def param_gives() -> void {
    // Only a string parameter can be one of an owner's strings.
    let some_str: [long] = [];
    for i in 1..len(fns) { if !fns[i].asm && fns[i].params.some(p => vars[p].isstr) { some_str += i } }
    let again = true;
    while again {
        again = false;
        for i in some_str {
            cur = i;
            stored(fn_body(fns[i]), (e: Node, cell: long) => {
                let v = var_of(e);
                if v >= 0 && cell >= 0 && vars[v].param && vars[v].fn == i && !vars[v].own {
                    let at = index_in(fns[i].params, v);
                    if at >= 0 && !(cell in fns[i].gives[at]) { fns[i].gives[at] += cell; again = true }
                }
            })
        }
        cur = 0
    }
}
def index_in(xs: [long], x: long) -> long { for i in 0..len(xs) { if xs[i] == x { return i } }; -1 }
def stored(n: Node, f: (Node, long) -> void) -> void {
    if n.k == K.assign {
        let i = var_ix[(n as Assign).name] ?? -1;
        if i >= 0 && vars[i].own { f((n as Assign).v, i) }
    } else if n.k == K.opassign && arr_id((n as OpAssign).tgt) >= 0 { f((n as OpAssign).v, store_cell((n as OpAssign).tgt)) }
    else if n.k == K.idxassign { f((n as IdxAssign).v, store_cell((n as IdxAssign).arr)) }
    else if n.k == K.call {
        let c = n as Call;
        if c.callee.k == K.dot && (c.callee as Dot).key in ["push", "enq", "unshift", "insert"] && len(c.args) > 0 { f(c.args[len(c.args) - 1], store_cell((c.callee as Dot).obj)) }
        else if id_of(c.callee) in ["push", "prepend"] && len(c.args) == 2 { f(c.args[1], store_cell(c.args[0])) }
        else if fn_of(c) >= 0 {
            let g = fns[fn_of(c)].gives;
            for i in 0..len(c.args) { if i < len(g) { for cell in g[i] { f(c.args[i], cell) } } }
        }
    }
    node_each_child(n, (e: Node) => stored(e, f))
}

// ── 5. the rewrite ───────────────────────────────────────────────────────

def eid(t: Type) -> long {
    let id = facts.fresh_eid(cu);
    facts.set_type_at(cu, id, t);
    id
}
def mk_id(name: str, t: Type, at: Node) -> Node { { eid: eid(t), k: K.id, v: name, line: at.line, col: at.col } }
def own_call(name: str, args: [Node], t: Type, at: Node) -> Node {
    { eid: eid(t), k: K.call, callee: mk_id(name, tvoid_(), at), args: args, names: [], order: [], line: at.line, col: at.col }
}
def mk_let(name: str, t: Type, v: Node, at: Node) -> Node {
    { eid: eid(tvoid_()), k: K.decl, kind: "let", name: name, typ: t, v: v, line: at.line, col: at.col, nline: at.line, ncol: at.col }
}
def mk_set(name: str, v: Node, at: Node) -> Node { { eid: eid(tvoid_()), k: K.assign, name: name, v: v, line: at.line, col: at.col } }
def mk_block(stmts: [Node], t: Type, at: Node) -> Node { { eid: eid(t), k: K.block, stmts: stmts, line: at.line, col: at.col } }
def mk_zero(at: Node) -> Node { { eid: eid({ k: K.tlong }), k: K.num, v: "0", line: at.line, col: at.col } }
def tmp(p: str) -> str { uid += 1; "$" + p + uid as str }
// No name of its own before the `$`: the lint must not report it.
def own_name(v: long) -> str { "$own$" + vars[v].name }
def own_id(v: long, at: Node) -> Node { mk_id(own_name(v), tstr_(), at) }
def mk_free(e: Node, at: Node) -> Node { own_call("str$free", [e], tvoid_(), at) }

// A copy for a borrower, in the memory of the iteration that borrows.
def copy(n: Node) -> Node {
    let c = own_call("str$dup", [n], tstr_(), n);
    facts.set_flags_at(cu, c.eid, facts.flags_at(cu, n.eid));
    c
}

// Evaluates without allocating.
def quiet(n: Node) -> bool {
    if facts.checked_alloc(cu, n) { return false }
    let k = n.k;
    if k == K.id { return !((n as Leaf).v in fn_ix) }
    if k == K.str || k == K.num || k == K.char || k == K.bool { return true }
    if k == K.dot { return (n as Dot).key == "length" && quiet((n as Dot).obj) }
    if k == K.index { let x = n as Index; return type_of(x.arr).k in [K.tarr, K.tarrfix, K.tstr] && quiet(x.arr) && quiet(x.idx) }
    if k == K.bin { return scalar(type_of(n)) && scalar(type_of((n as Bin).l)) && scalar(type_of((n as Bin).r)) && quiet((n as Bin).l) && quiet((n as Bin).r) }
    if k == K.cast { return scalar(type_of(n)) && scalar(type_of((n as Narrow).e)) && quiet((n as Narrow).e) }
    false
}

// One allocation, and it is the result: always a new string, never a literal
// the emitter folded or an operand it gave back.
def clean(n: Node) -> bool {
    if facts.checked_alloc(cu, n) || !is_str(n) { return false }
    if n.k == K.cast { return type_of((n as Narrow).e).k == K.tlong && quiet((n as Narrow).e) }
    if n.k == K.bin {
        let b = n as Bin;
        if b.op != "+" || !is_str(b.l) || !is_str(b.r) || !quiet(b.l) || !quiet(b.r) { return false }
        let l = var_of(b.l);
        let r = var_of(b.r);
        return l >= 0 || r >= 0
    }
    n.k == K.slice && is_str((n as Slice).arr) && quiet((n as Slice).arr) && quiet((n as Slice).lo) && quiet((n as Slice).hi)
}

// Statements that leave `e`, as a string of its own outside every region, in
// the new name they declare.
def take(e: Node, name: str, out: [Node]) -> void {
    if clean(e) {
        owned[e.eid] = true;
        out += mk_let(name, tstr_(), mk_zero(e), e);
        out += own_call("heap$", [mk_set(name, e, e)], tvoid_(), e)
    } else { out += mk_let(name, tstr_(), own_call("str$hold", [e], tstr_(), e), e) }
}

def done(out: [Node], used: bool, value: Node, at: Node) -> Node {
    if used { out += value; mk_block(out, facts.checked_type(cu, value), at) }
    else { mk_block(out, tvoid_(), at) }
}

def set_owner(v: long, e: Node, used: bool, at: Node) -> Node {
    let name = tmp("n");
    let out: [Node] = [];
    if immortal(e) {
        out += mk_let(name, tstr_(), e, at);
        out += mk_free(own_id(v, at), at);
        out += mk_set(own_name(v), mk_zero(at), at);
        out += mk_set(vars[v].name, mk_id(name, tstr_(), at), at)
    } else {
        take(e, name, out);
        out += mk_free(own_id(v, at), at);
        out += mk_set(vars[v].name, mk_id(name, tstr_(), at), at);
        out += mk_set(own_name(v), mk_id(name, tstr_(), at), at)
    }
    done(out, used, mk_id(vars[v].name, tstr_(), at), at)
}

// Store the string `e` in class `c`; `put` makes the store from the value.
// `into` is the variable for the statement's own value, or "".
def store(c: long, e: Node, put0: (Node) -> Node, at: Node, out: [Node], into: str) -> void {
    let put = (v: Node) => into == "" ? put0(v) : mk_set(into, put0(v), at);
    if !frees(c) && immortal(e) { out += own_call("heap$", [put(e)], tvoid_(), at); return }
    if !frees(c) && clean(e) { owned[e.eid] = true; out += own_call("heap$", [put(e)], tvoid_(), at); return }
    let name = tmp("n");
    take(e, name, out);
    out += own_call("heap$", [put(mk_id(name, tstr_(), at))], tvoid_(), at)
}

// A value in a place that ends before `live` can free it, or keeps it.
def val(n: Node, live: Cells) -> Node { unlent(rw(n, true), live, false) }
def kept(n: Node) -> Node { unlent(rw(n, true), none_(), true) }
// `c ? s : none` is no string, but one of its branches is.
def unlent(m: Node, live: Cells, all: bool) -> Node {
    if !all && len(live) == 0 { return m }
    if is_str(m) { let l = loans(m); return (all ? len(l) > 0 : meet(l, live)) ? copy(m) : m }
    if m.k == K.kw_if {
        let f = m as If;
        f.then = unlent(f.then, live, all);
        if f.has_else { f.els = unlent(f.els, live, all) }
    } else if m.k == K.block {
        let b = m as Block;
        let i = len(b.stmts) - 1;
        if i >= 0 { b.stmts[i] = unlent(b.stmts[i], live, all) }
    }
    m
}
// Code that may give a variable another array.
def runs(n: Node) -> bool {
    if n.k == K.call && !region_name(n as Call) && !(id_of((n as Call).callee) in READERS) && ((n as Call).callee.k != K.dot || !(type_of(((n as Call).callee as Dot).obj).k in [K.tstr, K.tarr])) { return true }
    if n.k in [K.assign, K.func] { return true }
    let hit = false;
    node_each_child(n, (e: Node) => { if runs(e) { hit = true } });
    hit
}
// The array a store goes to is read before the value: `a[0] = f()` stores in
// the array `a` was, whatever `f` does.
def fixed_arr(arr: Node, vs: [Node], out: [Node]) -> Node {
    let v = var_of(arr);
    if !vars[v].has_set || !vs.some(runs) { return arr }
    let name = tmp("a");
    out += mk_let(name, type_of(arr), arr, arr);
    mk_id(name, type_of(arr), arr)
}
def others(ns: [Node], i: long) -> Cells {
    let out: Cells = {};
    for j in 0..len(ns) { if j != i { drops_in(ns[j], out) } }
    out
}

// `after`: what may be freed by code of this block that is not in it now.
def rw_block(b: Block, used: bool, keep: bool, after: Cells) -> void {
    let out: [Node] = [];
    let mine: Cells = {};       // what the end of this block frees
    let n = len(b.stmts);
    for s in b.stmts { if s.k == K.un { deferred_in(s, mine) } }
    if cur > 0 && b.eid == body_eid {
        for p in fns[cur].params {
            if !vars[p].own { continue }
            mine[p] = true;
            out += mk_let(own_name(p), tstr_(), mk_zero(b), b);
            out += deferred(p, b)
        }
        body_eid = -1
    }
    for i in 0..n {
        let s = b.stmts[i];
        if s.k == K.decl && !is_def(s as Decl) {
            let d = s as Decl;
            let v = var_ix[d.name]!;
            let o = vars[v];
            if o.own {
                if immortal(d.v) || fns[cur].visits == 1 {
                    d.v = kept(d.v);
                    out += s;
                    out += mk_let(own_name(v), tstr_(), mk_zero(s), s)
                } else {
                    let name = tmp("n");
                    take(rw(d.v, true), name, out);
                    d.v = mk_id(name, tstr_(), s);
                    out += s;
                    out += mk_let(own_name(v), tstr_(), mk_id(name, tstr_(), s), s)
                }
                if !o.top { mine[v] = true; out += deferred(v, s) }
                continue
            }
            if o.isstr && is_str(d.v) {
                if !o.top && !o.odd { o.live = none_(); add_all(o.live, after); for j in i + 1..n { drops_in(b.stmts[j], o.live) } }
                d.v = val(d.v, o.live)
            } else { d.v = kept_arr(d.v, o.cls) }
            out += s;
            continue
        }
        let last = i == n - 1;
        let m = rw(s, used && last);
        if last && used { m = unlent(m, mine, keep) }
        out += m
    }
    b.stmts = out
}
def deferred(v: long, at: Node) -> Node {
    let act = mk_block([mk_free(own_id(v, at), at)], tvoid_(), at);
    { eid: eid(tvoid_()), k: K.un, op: "defer", e: act, line: at.line, col: at.col }
}

// An array literal of a class: its strings are the class's from the start.
def kept_arr(n: Node, c: long) -> Node {
    if c >= 0 && n.k == K.array && frees(root(c)) {
        let a = n as ArrLit;
        for i in 0..len(a.elems) { a.elems[i] = own_call("str$hold", [rw(a.elems[i], true)], tstr_(), a.elems[i]) }
        return n
    }
    if n.k == K.kw_if && c >= 0 {
        let f = n as If;
        f.cond = rw(f.cond, true);
        f.then = kept_arr(f.then, c);
        if f.has_else { f.els = kept_arr(f.els, c) }
        return n
    }
    if n.k == K.block && c >= 0 && len((n as Block).stmts) > 0 {
        let b = n as Block;
        let tail = b.stmts[len(b.stmts) - 1];
        b.stmts.remove(len(b.stmts) - 1);
        rw_block(b, false, false, drops(tail));
        b.stmts += kept_arr(tail, c);
        return n
    }
    kept(n)
}

def rw_fn(i: long, func: Func) -> void {
    if len(func.label) > 0 { return }
    facts.open_func(cu, func);
    let was = cur;
    let wb = body_eid;
    cur = i;
    for j in 0..len(func.defs) { func.defs[j] = kept(func.defs[j]) }
    if func.body.k == K.block { body_eid = func.body.eid }
    if fns[i].cls >= 0 { func.body = kept_arr(func.body, fns[i].cls) }
    else if func.body.k == K.block {
        rw_block(func.body as Block, !fns[i].void_, fns[i].value || !fns[i].isstr, none_())
    } else { func.body = fns[i].value || !fns[i].isstr ? kept(func.body) : rw(func.body, true) }
    cur = was;
    facts.save_body(cu, func);
    body_eid = wb
}

def rw_list(ns: [Node]) -> void { for i in 0..len(ns) { ns[i] = kept(ns[i]) } }

// `a + b + c + d` over strings is one join of all its parts (native.y gen_cat),
// so each part is still in use while the parts after it run. `later`: what
// those may free.
def rw_bin(b: Bin, later: Cells) -> void {
    // `a + s`, `s :: a`: a new array holds the string
    if !is_str(b) && !scalar(type_of(b)) { b.l = kept(b.l); b.r = kept(b.r); return }
    let after = drops(b.r);
    add_all(after, later);
    if b.op == "+" && is_str(b) && b.l.k == K.bin && (b.l as Bin).op == "+" && is_str(b.l) { self(b.l as Bin, after) }
    else { b.l = val(b.l, after) }
    b.r = val(b.r, later)
}

def rw(n: Node, used: bool) -> Node {
    let k = n.k;
    if k == K.block { rw_block(n as Block, used, false, none_()) }
    else if k == K.decl {
        let d = n as Decl;
        if is_def(d) { rw_fn(fn_ix[d.name]!, d.v as Func) } else { d.v = kept(d.v) }
    } else if k == K.func { rw_fn(fn_ix["$lambda" + n.eid as str]!, n as Func) }
    else if k == K.assign { return rw_assign(n as Assign, used) }
    else if k == K.opassign { return rw_op(n as OpAssign, used) }
    else if k == K.idxassign { return rw_put(n as IdxAssign, used) }
    else if k == K.call { return rw_call(n as Call, used) }
    else if k == K.ret {
        let r = n as Wrap;
        if fns[cur].cls >= 0 { r.e = kept_arr(r.e, fns[cur].cls); return n }
        r.e = unlent(rw(r.e, true), fns[cur].ends, fns[cur].value || !fns[cur].isstr)
    } else if k == K.kw_if {
        let f = n as If;
        f.cond = rw(f.cond, true);
        f.then = rw(f.then, used);
        if f.has_else { f.els = rw(f.els, used) }
    } else if k == K.kw_while { let w = n as While; w.cond = rw(w.cond, true); w.body = rw(w.body, false) }
    else if k == K.kw_for { let f = n as For; f.init = rw(f.init, false); f.cond = rw(f.cond, true); f.step = rw(f.step, false); f.body = rw(f.body, false) }
    else if k == K.forrange { let f = n as ForRange; f.lo = rw(f.lo, true); f.hi = rw(f.hi, true); f.body = rw(f.body, false) }
    else if k == K.kw_foreach {
        let f = n as Foreach;
        f.iter = val(f.iter, drops(f.body));
        f.body = rw(f.body, false)
    } else if k == K.bin { rw_bin(n as Bin, none_()) }
    else if k == K.index { let x = n as Index; x.arr = val(x.arr, drops(x.idx)); x.idx = rw(x.idx, true) }
    else if k == K.slice {
        let s = n as Slice;
        s.arr = val(s.arr, others([s.arr, s.lo, s.hi], 0));
        s.lo = rw(s.lo, true);
        s.hi = rw(s.hi, true)
    } else if k == K.dot { let d = n as Dot; d.obj = rw(d.obj, true) }
    else if k == K.cast || k == K.convert || k == K.narrow {
        let c = n as Narrow;
        // to a string it is the string; boxed, something keeps it
        if is_str(n) || scalar(type_of(n)) { c.e = rw(c.e, true) } else { c.e = kept(c.e) }
    } else if k == K.un && (n as Un).op == "defer" { rw_defer(n as Un) }
    else if k == K.un { (n as Un).e = rw((n as Un).e, true) }
    else if k == K.incdec { return n }
    else if k == K.array { rw_list((n as ArrLit).elems) }
    else if k == K.arrrep { (n as ArrRep).v = kept((n as ArrRep).v) }
    else if k == K.rec || k == K.map { rw_list((n as RecLit).vals) }
    else if k == K.setlit { rw_list((n as ArrLit).elems) }
    else if k == K.dotassign { let a = n as DotAssign; a.obj = rw(a.obj, true); a.v = kept(a.v) }
    else if k == K.store { let a = n as Store; a.p = rw(a.p, true); a.v = kept(a.v) }
    else if k == K.sliceassign { let a = n as SliceAssign; a.lo = rw(a.lo, true); a.hi = rw(a.hi, true); a.v = kept(a.v) }
    else if k == K.trycatch { let tc = n as TryCatch; tc.body = rw(tc.body, !tc.block); tc.handler = rw(tc.handler, used) }
    else if k == K.matchend { (n as Wrap).e = rw((n as Wrap).e, true) }
    else if k == K.addr || k == K.deref { (n as Wrap).e = rw((n as Wrap).e, true) }
    n
}

// What `defer f(x)` saves must last until the scope ends.
def rw_defer(u: Un) -> void {
    if u.e.k != K.call { u.e = rw(u.e, false); return }
    let c = u.e as Call;
    let f = fn_of(c);
    if c.callee.k == K.dot { let d = c.callee as Dot; d.obj = kept(d.obj) } else if c.callee.k != K.id { c.callee = rw(c.callee, true) }
    for i in 0..len(c.args) {
        let p = f >= 0 && i < len(fns[f].params) ? vars[fns[f].params[i]].cls : -1;
        c.args[i] = p >= 0 ? kept_arr(c.args[i], p) : saved(c.args[i])
    }
}
// The parts of a joined string one by one: a deferred print saves each.
def saved(n: Node) -> Node {
    if n.k == K.bin && (n as Bin).op == "+" && is_str(n) { let b = n as Bin; b.l = saved(b.l); b.r = saved(b.r); return n }
    if n.k == K.cast && is_str(n) { (n as Narrow).e = kept((n as Narrow).e); return n }
    kept(n)
}

def rw_assign(a: Assign, used: bool) -> Node {
    let v = var_ix[a.name] ?? -1;
    if v < 0 { a.v = kept(a.v); return a }
    if vars[v].own { return set_owner(v, rw(a.v, true), used, a) }
    if vars[v].isstr && is_str(a.v) {
        if vars[v].top || vars[v].odd { vars[v].live[ANY] = true }
        a.v = val(a.v, vars[v].live)
    } else { a.v = kept_arr(a.v, vars[v].cls) }
    a
}

def rw_op(a: OpAssign, used: bool) -> Node {
    let v = var_of(a.tgt);
    let c = arr_id(a.tgt);
    let node: Node = a;
    if v >= 0 && vars[v].own {
        let x = mk_id(a.tgt.k == K.id ? id_of(a.tgt) : "", tstr_(), a);
        if v in drops(a.v) || ANY in drops(a.v) {
            let sum: Node = { eid: eid(tstr_()), k: K.bin, op: "+", l: copy(x), r: rw(a.v, true), line: a.line, col: a.col };
            return set_owner(v, sum, used, a)
        }
        let e = rw(a.v, true);
        let app = own_call(is_str(e) ? "str$app" : "str$appb", [x, e, own_id(v, a)], tstr_(), a);
        let out: [Node] = [mk_set(vars[v].name, app, a), mk_set(own_name(v), mk_id(vars[v].name, tstr_(), a), a)];
        return done(out, used, mk_id(vars[v].name, tstr_(), a), a)
    }
    if c >= 0 {
        let tail = mk_id(id_of(a.tgt), facts.checked_type(cu, a.tgt), a);
        if is_str(a.v) {
            if !tracked(c) { a.v = kept(a.v); lend(c, a.v, a); return a }
            let out: [Node] = [];
            let to = fixed_arr(a.tgt, [a.v], out);
            store(c, rw(a.v, true), (e: Node) => { let s: Node = { eid: eid(facts.checked_type(cu, a)), k: K.opassign, op: a.op, tgt: to, v: e, line: a.line, col: a.col }; s }, a, out, "");
            if to != a.tgt { out += mk_set(id_of(a.tgt), to, a) }
            return done(out, used, tail, a)
        }
        if strs(type_of(a.v)) && tracked(c) && a.op == "+" {
            let from = arr_id(a.v);
            if from >= 0 && permanent(from) && !frees(c) { return done([own_call("heap$", [node], tvoid_(), a)], used, tail, a) }
            // the strings of an array this pass does not own: one copy each
            let e = tmp("e");
            let list = tmp("l");
            let body: [Node] = [];
            let out: [Node] = [];
            let to = fixed_arr(a.tgt, [a.v], out);
            store(c, mk_id(e, tstr_(), a), (x: Node) => { let s: Node = { eid: eid(facts.checked_type(cu, a.tgt)), k: K.opassign, op: "+", tgt: to, v: x, line: a.line, col: a.col }; s }, a, body, "");
            let walk: Node = { eid: eid(tvoid_()), k: K.kw_foreach, name: e, other: "", iter: mk_id(list, facts.checked_type(cu, a.v), a), body: mk_block(body, tvoid_(), a), line: a.line, col: a.col };
            out += mk_let(list, facts.checked_type(cu, a.v), rw(a.v, true), a);
            out += walk;
            if to != a.tgt { out += mk_set(id_of(a.tgt), to, a) }
            return done(out, used, tail, a)
        }
        a.v = kept(a.v);
        return a
    }
    if a.tgt.k == K.index { let x = a.tgt as Index; x.arr = rw(x.arr, true); x.idx = kept(x.idx) }
    else if a.tgt.k != K.id { a.tgt = rw(a.tgt, true) }
    if strs(type_of(a.tgt)) && is_str(a.v) { a.v = kept(a.v); lend(0, a.v, a) } else { a.v = kept(a.v) }
    a
}

// Nothing leaves this array, so its strings are live as long as it is; where
// it came from this pass does not know, and it need not.
def lend(c: long, e: Node, at: Node) -> void {
    if classes[root(c)].drops { return }
    if clean(e) { owned[e.eid] = true } else { lends[at.eid] = true }
}

def rw_put(a: IdxAssign, used: bool) -> Node {
    let c = arr_id(a.arr);
    if c < 0 || !frees(c) || !is_str(a.v) { if a.arr.k != K.id { a.arr = rw(a.arr, true) }; a.idx = kept(a.idx); a.v = kept(a.v); return a }
    let i = tmp("i");
    let name = tmp("n");
    let long_: Type = { k: K.tlong };
    let out: [Node] = [];
    let arr = fixed_arr(a.arr, [a.idx, a.v], out);
    out += mk_let(i, long_, rw(a.idx, true), a);
    take(rw(a.v, true), name, out);
    let old: Node = { eid: eid(tstr_()), k: K.index, arr: arr, idx: mk_id(i, long_, a), line: a.line, col: a.col };
    out += mk_free(old, a);
    out += { eid: eid(tstr_()), k: K.idxassign, arr: arr, idx: mk_id(i, long_, a), v: mk_id(name, tstr_(), a), line: a.line, col: a.col };
    temps[name] = cell_set(class_cell(c));
    done(out, used, mk_id(name, tstr_(), a), a)
}

def rw_call(c: Call, used: bool) -> Node {
    let node: Node = c;
    let callee = c.callee;
    let args = c.args;
    if callee.k == K.dot {
        let d = callee as Dot;
        let a = arr_id(d.obj);
        if a >= 0 && tracked(a) {
            if d.key in ["push", "enq", "unshift", "insert"] {
                let at = len(args) - 1;
                let out: [Node] = [];
                let i = "";
                let long_: Type = { k: K.tlong };
                let into = used && d.key != "insert" ? tmp("r") : "";
                if into != "" { out += mk_let(into, long_, mk_zero(c), c) }
                let dot: Node = { ...d, obj: fixed_arr(d.obj, args, out) };
                if at == 1 { i = tmp("i"); out += mk_let(i, long_, rw(args[0], true), c) }
                store(a, rw(args[at], true), (e: Node) => {
                    let s: Node = { ...c, callee: dot, eid: eid(facts.checked_type(cu, c)), args: at == 1 ? [mk_id(i, long_, c), e] : [e] };
                    s
                }, c, out, into);
                return done(out, into != "", mk_id(into, long_, c), c)
            }
            if frees(a) && d.key in ["pop", "shift", "deq", "remove"] {
                for i in 0..len(args) { args[i] = rw(args[i], true) }
                if d.key == "remove" {
                    return used ? own_call("str$keep", [node], tstr_(), c) : mk_free(node, c)
                }
                let opt_t: Type = { k: K.topt, of: tstr_() };
                let nm = tmp("p");
                let pv = mk_id(nm, opt_t, c);
                let test = own_call("is_some", [pv], { k: K.tbool }, c);
                let un = own_call("unwrap", [pv], tstr_(), c);
                if used {
                    let kept = own_call("some", [own_call("str$keep", [un], tstr_(), c)], opt_t, c);
                    let none_n: Node = { eid: eid(opt_t), k: K.id, v: "none", line: c.line, col: c.col };
                    let cond: Node = { eid: eid(opt_t), k: K.kw_if, cond: test, then: mk_block([kept], opt_t, c), els: mk_block([none_n], opt_t, c), has_else: true, line: c.line, col: c.col };
                    return mk_block([mk_let(nm, opt_t, node, c), cond], opt_t, c)
                }
                let empty_blk = mk_block([], tvoid_(), c);
                let cond: Node = { eid: eid(tvoid_()), k: K.kw_if, cond: test, then: mk_block([mk_free(un, c)], tvoid_(), c), els: empty_blk, has_else: false, line: c.line, col: c.col };
                return mk_block([mk_let(nm, opt_t, node, c), cond], tvoid_(), c)
            }
        } else if a < 0 { d.obj = val(d.obj, others(args, -1)) }
        let str_ = is_str(d.obj);
        let arr_push = strs(type_of(d.obj)) && d.key in ["push", "enq", "unshift", "insert"];
        for i in 0..len(args) {
            // a string method only reads, but `lines` and its like may keep
            args[i] = str_ && (is_str(c) || scalar(type_of(c)) || d.key == "split") ? val(args[i], others(args, i)) : kept(args[i])
        }
        if str_ && !is_str(c) && !scalar(type_of(c)) && !(d.key in ["split", "bytes"]) && len(loans(d.obj)) > 0 { d.obj = copy(d.obj) }
        if arr_push && len(args) == 1 { lend(a < 0 ? 0 : a, args[0], c) }
        return c
    }
    let name = id_of(callee);
    if region_name(c) { for i in 0..len(args) { args[i] = rw(args[i], false) }; return c }
    let f = fn_of(c);
    if f >= 0 && !fns[f].asm {
        for i in 0..len(args) {
            if i >= len(fns[f].params) { args[i] = kept(args[i]); continue }
            let p = vars[fns[f].params[i]];
            if p.isstr && !(p.odd && !p.own) {
                let live = others(args, i);
                add_all(live, fns[f].drops);
                args[i] = val(args[i], live)
            } else { args[i] = kept_arr(args[i], p.cls) }
        }
        return c
    }
    if name in ["push", "prepend"] && len(args) == 2 && strs(type_of(args[0])) && is_str(args[1]) {
        let a = arr_id(args[0]);
        if a >= 0 && tracked(a) {
            let out: [Node] = [];
            let to = fixed_arr(args[0], [args[1]], out);
            store(a, rw(args[1], true), (e: Node) => { let s: Node = { ...c, eid: eid(facts.checked_type(cu, c)), args: [to, e] }; s }, c, out, "");
            return done(out, used, to, c)
        }
        args[1] = kept(args[1]);
        return c
    }
    let known = name in var_ix || name == "";
    let kind = types.bind_kind(name);
    let ext = !known && kind != "" && kind != "intrinsic";
    let reads = is_str(c) || scalar(type_of(c));
    for i in 0..len(args) {
        let e = args[i];
        if !known && reads && (ext ? !escape.esc_keeps(name, i) : (name in READERS)) {
            let live = others(args, i);
            // a callback the extern runs while it still reads this
            args[i] = val(e, live)
        } else { args[i] = kept(e) }
    }
    if name == "" { c.callee = rw(callee, true) }
    c
}

// ── the pass ─────────────────────────────────────────────────────────────

// Rewrite the program's statements. False: nothing here to own.
def own_program(checked: CheckedUnit, origin: Origin, stmts: [Node]) -> [Diag] {
    cu = checked;
    own_origin = some(origin);
    vars = [];
    var_ix = {};
    fns = [{ name: "", func: none, params: [], rets: [], cls: -1, value: false, asm: false, void_: true, isstr: false, visits: 1, drops: none_(), loans: none_(), ends: none_(), gives: [] }];
    fn_ix = {};
    sites = [];
    classes = [];
    class_new("");
    cur = 0;
    loops = 0;
    inner = 0;
    threads = false;
    strange = false;
    wild = false;
    temps = {};
    uid = 0;
    eithers = {};
    own_errs = [];
    owned = {};
    lends = {};
    rewrote = false;
    let top: Block = { eid: 0, k: K.block, stmts: stmts, line: 1, col: 1 };
    for s in stmts { facts.open_stmt(cu, s); declare(s, true) }
    for s in stmts { facts.open_stmt(cu, s); find_values(s) }
    reads_only();
    for s in stmts {
        facts.open_stmt(cu, s);
        if s.k == K.decl { look_decl(s as Decl, true) } else { look_stmt(s) }
    }
    // Another thread may be reading what this one frees.
    if threads || strange { return [] }
    count_visits();
    choose();
    let again = true;
    while again {
        summarize();
        again = false;
        for s in stmts { facts.open_stmt(cu, s); if walks(s) { again = true } }
    }
    way_out();
    param_gives();
    read_owners();
    for i in 1..len(fns) { if !fns[i].asm { cur = i; let st: Flow = { ids: {}, given: {} }; gives(st, fn_body(fns[i])); left(st) } }
    cur = 0;
    gives({ ids: {}, given: {} }, top);
    if len(own_errs) > 0 { return own_errs }
    rewrote = true;
    let body = top.stmts[:];
    top.stmts = body;
    rw_block(top, false, false, none_());
    while len(stmts) > 0 { stmts.remove(len(stmts) - 1); }
    for s in top.stmts { stmts += s };
    []
}

def own_finish_tree() -> void {
    vars = [];
    fns = [];
    classes = [];
    eithers = {};
    cu = facts.checked_empty();
    own_origin = none
}

export { own_finish_tree, own_program, owned, lends, rewrote };
