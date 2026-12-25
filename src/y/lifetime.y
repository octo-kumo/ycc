// Allocation effects after escape.y has placed the proved regions.
// A caller's region discharges ordinary allocations, including repeated ones;
// heap blocks bypass it. Effects travel with Unit.fx in the std/package pack.
import tags from "./tags.y";
import facts from "./checked.y";
import parser from "./parser.y";
import types from "./types.y";
import lint from "./lint.y";
import escape from "./escape.y";
import resolve from "./resolve.y";

const L_ALLOC = 1;
const L_HEAP = 2;
const L_REPEAT = 4;
const L_HREPEAT = 8;
const L_THREAD = 16;
const L_UNKNOWN = 32;
const L_LOOP = 64; // repeated within one invocation, rather than recursion
// Calls a callback its caller passed: once, or in a loop. A packed function cannot know
// what that callback does. Whoever calls it does, and counts the callback as its own call.
const L_CALLS = 128;
const L_EACH = 256;
const L_RAW_ALLOC = 512; // strict allocation: never cleared by region/own/process
const L_BAD = 60;
type LifeFn = { name: str, bits: long, body: bool, params: [str], eff: long, line: long, col: long };
type LifeCall = { name: str, args: [Node] };
type LifeUse = { from: long, name: str, bits: long, repeat: bool, region: bool, heap: bool, process: bool, noalloc: bool, line: long, col: long, what: str, seen: long };
// LifeUse.seen, for the callbacks an imported function calls: this call's arguments were
// counted, or nobody saw what it was given.
const SEEN = 1;
const UNSEEN = 2;
type LifeSt = { cu: CheckedUnit, fns: [LifeFn], ix: NameIx, uses: [LifeUse], calls: [LifeCall], values: [str], aliases: {str => str}, given: [str], imports: long, cur: long, loops: long, regions: long, heap: bool, process: bool, closed: bool };
let life_state: LifeSt = { cu: facts.checked_new(0), fns: [], ix: parser.nameix_new(2), uses: [], calls: [], values: [], aliases: {}, given: [], imports: 0, cur: 0, loops: 0, regions: 0, heap: false, process: false, closed: false };
let life_init = 0;

// Audited runtime assembly primitives. All other ndefs require a proof the
// source checker cannot obtain from a signature alone.
def life_asm_bits(label: str) -> long {
    if (label == "y_bytes_zero") { L_ALLOC | L_RAW_ALLOC }
    else if label.starts_with("y_own_") { L_RAW_ALLOC } // the caller frees what they return, but it still allocates
    else if label == "y_bigint_abs" { L_ALLOC | L_RAW_ALLOC }
    else if escape.numeric_runtime(label) || label in ["y_bigint_min", "y_bigint_max", "y_bigint_clamp"] { 0 }
    else if (label in ["y_os_space", "y_host_machine", "y_host_os", "y_os_exe_path", "y_os_system_certs", "y_copy_fwd", "y_to_int", "y_fbits", "y_bitsf", "y_sqrt", "y_int_trap", "y_len_stop",
        "y_sum", "y_dot", "y_scale", "y_axpy", "y_min_of", "y_max_of", "y_exp", "y_log", "y_sin", "y_cos", "y_pow",
        "y_mem_gc_all", "y_mem_gc_live", "y_mem_gc_last"]) { 0 }
    else { L_UNKNOWN | L_RAW_ALLOC }
};

def life_type(st: LifeSt, node: Node) -> Type { types.unfold(facts.checked_type(st.cu, node)) };

def life_ref(t: Type) -> bool {
    let k = t.k;
    k == K.tstr || k == K.tarr || k == K.tarrfix || k == K.trec || k == K.tunion || k == K.tmap || k == K.tset || k == K.topt || k == K.tbigint || k == K.tfunc
};

def life_use(st: LifeSt, node: Node, name: str, bits: long, what: str) -> void {
    st.uses += { from: st.cur, name: name, bits: bits, repeat: st.loops > 0, region: st.regions > 0, heap: st.heap, process: st.process, noalloc: false, line: node.line, col: node.col, what: what, seen: 0 };
};

// Strings own.y gave an owner, by expression: freed by it, or held as long as
// the array that holds them.
let life_owned: {long => bool} = {};
def life_own(owned: {long => bool}) -> void { life_owned = owned }

def life_alloc(st: LifeSt, node: Node, what: str) -> void {
    if len(life_owned) == 0 || !(node.eid in life_owned) { life_use(st, node, "", L_ALLOC | L_RAW_ALLOC, what) }
    else { life_use(st, node, "", L_RAW_ALLOC, what) }
};

def life_raw_alloc(st: LifeSt, node: Node, what: str) -> void {
    life_use(st, node, "", L_RAW_ALLOC, what)
};

def life_cell(st: LifeSt, node: Node, name: str) -> void {
    if escape.esc_captured(name) { life_alloc(st, node, "the variable '" + life_disp(name) + "', which a closure uses") }
}

def life_list(st: LifeSt, nodes: [Node]) -> void {
    foreach (n in nodes) { life_walk(st, n); };
};

def life_fn(st: LifeSt, func: Func, name: str) -> long {
    let fi = len(st.fns);
    let params: [str] = [];
    for pi in 0..len(func.params) {
        params += if (types.unfold(func.ptypes[pi]).k == K.tfunc) { func.params[pi] } else { "" };
    };
    let init_bits = if (len(func.label) > 0) {
        let ab = life_asm_bits(func.label);
        if ((func.eff & parser.P_NOALLOC) != 0) { ab & ~L_RAW_ALLOC } else { ab }
    } else { 0 };
    st.fns += { name: name, bits: init_bits, body: len(func.label) == 0, params: params, eff: func.eff, line: func.line, col: func.col };
    if (len(name) > 0) { parser.nameix_put(st.ix, name, fi); };
    let cur = st.cur;
    let loops = st.loops;
    let regions = st.regions;
    let heap = st.heap;
    let process = st.process;
    st.cur = fi;
    st.loops = 0;
    st.regions = 0;
    st.heap = false;
    st.process = false;
    if (len(func.label) == 0) {
        for p in func.params { life_cell(st, func.body, p) }
        life_walk(st, func.body);
    };
    // Defaults are evaluated at a call too.
    life_list(st, func.defs);
    st.cur = cur;
    st.loops = loops;
    st.regions = regions;
    st.heap = heap;
    st.process = process;
    fi
};

let life_unboxed: {long => bool} = {};
def life_lambda(node: Node) -> str { "$life$" + node.eid as str };

def life_callback(st: LifeSt, arg: Node, at: Node, repeated: bool) -> void {
    let old = st.loops;
    if (repeated) { st.loops = old + 1; };
    let name = if (arg.k == K.func) { life_lambda(arg) } else if (arg.k == K.id) { let l = arg as Leaf; l.v } else { "" };
    let ct = life_type(st, arg);
    let noalloc_cb = ct.k == K.tfunc && ((ct as TFunc).eff & parser.P_NOALLOC) != 0;
    let is_direct = arg.k == K.func || (arg.k == K.id && types.bind_kind(name) == "func");
    if (noalloc_cb) {
        life_use(st, at, "", 0, "this callback");
        st.uses[len(st.uses) - 1].noalloc = true;
    } else {
        let raw = if (!is_direct) { L_RAW_ALLOC } else { 0 };
        life_use(st, at, name, (if (len(name) == 0) { L_UNKNOWN } else { 0 }) | raw, "this callback");
    };
    st.loops = old;
};

// Array lowering passes elements/indexes to the callback using its declared
// parameter types. Those calls may box or promote an argument per element.
def life_callback_args(st: LifeSt, arg: Node, actual: [Type], at: Node) -> void {
    let ft = life_type(st, arg);
    if (arg.k == K.func) {
        let f = arg as Func;
        ft = { k: K.tfunc, args: f.ptypes, ret: f.ret, eff: f.eff };
    };
    if (ft.k == K.tfunc) {
        let f = ft as TFunc;
        for i in 0..len(actual) {
            if (i < len(f.args) && types.alloc_conversion(actual[i], f.args[i], false)) {
                let old = st.loops;
                st.loops = old + 1;
                life_alloc(st, at, "this callback argument's conversion");
                st.loops = old;
            };
        };
    };
};

def life_loop(st: LifeSt, nodes: [Node], at: Node, name: str) -> void {
    st.loops++;
    // The loop marker lives in the body, but the same region covers the
    // condition and step. Initialization and range bounds run before entry.
    let region_count = st.regions;
    let heap = st.heap;
    if escape.auto_is(nodes[len(nodes) - 1]) { st.regions++; st.heap = false }
    life_cell(st, at, name);
    life_list(st, nodes);
    st.regions = region_count;
    st.heap = heap;
    st.loops--
}

def life_walk(st: LifeSt, node: Node) -> void {
    if (facts.checked_alloc(st.cu, node)) { life_alloc(st, node, "this implicit allocating conversion"); };
    let k = node.k;
    if (k == K.decl) {
        let d = node as Decl;
        if (d.v.k == K.func) {
            let f = d.v as Func;
            life_fn(st, f, d.name);
            // A nested def may capture. A top-level def has a static label.
            if (st.cur > 0) { life_alloc(st, node, "this closure"); };
        } else {
            // A typed reference to a statically chosen function has that
            // function's effects until the binding can be written through.
            if (d.typ.k == K.tfunc || life_type(st, d.v).k == K.tfunc) && d.v.k == K.id {
                let target = (d.v as Leaf).v;
                if types.bind_kind(target) == "func" { st.aliases[d.name] = target }
            }
            life_cell(st, node, d.name);
            self(st, d.v)
        }
    } else if (k == K.func) {
        let f = node as Func;
        life_fn(st, f, life_lambda(node));
        st.values += life_lambda(node);
        life_alloc(st, node, "this closure");
    } else if (k == K.block) {
        let b = node as Block;
        let bt = life_type(st, node);
        let n = len(b.stmts);
        for i in 0..n {
            let s = b.stmts[i];
            if ((i + 1 < n || bt.k == K.tvoid) && s.k == K.call && s.eid != 0) {
                life_unboxed[s.eid] = true;
            };
            self(st, s);
        };
    } else if (k == K.call) {
        let c = node as Call;
        if (c.callee.k == K.id && len(c.args) == 1 && c.args[0].k == K.call && c.args[0].eid != 0) {
            let cn = (c.callee as Leaf).v;
            if (cn == "unwrap" || cn == "is_some") { life_unboxed[c.args[0].eid] = true; };
        };
        life_call(st, c);
    } else if k == K.ret && st.loops > 0 && escape.no_jump((node as Wrap).e) {
        // A return expression runs at most once per invocation. Loops in
        // the expression and repeated or recursive callers still count.
        let loops = st.loops;
        st.loops = 0;
        self(st, (node as Wrap).e);
        st.loops = loops
    } else if k == K.opassign && escape.extend_slice(node as OpAssign) {
        let a = node as OpAssign;
        self(st, a.tgt);
        node_each_child(a.v, (child: Node) => life_walk(st, child));
        life_raw_alloc(st, node, "this array append");
    } else if (k == K.kw_while) {
        let w = node as While;
        life_loop(st, [w.cond, w.body], node, "");
    } else if (k == K.kw_for) {
        let f = node as For;
        self(st, f.init);
        life_loop(st, [f.cond, f.step, f.body], node, "");
    } else if (k == K.kw_foreach) {
        let f = node as Foreach;
        self(st, f.iter);
        life_loop(st, [f.body], node, f.name);
    } else if (k == K.forrange) {
        let f = node as ForRange;
        life_list(st, [f.lo, f.hi]);
        life_loop(st, [f.body], node, f.name);
    } else {
        let written = k == K.assign ? (node as Assign).name : k == K.addr && (node as Wrap).e.k == K.id ? ((node as Wrap).e as Leaf).v : "";
        if written != "" {
            if len(st.aliases) > 0 && written in st.aliases { st.aliases[written] = "" }
            // A function variable or callback parameter that is given another
            // function no longer has the effects of the first.
            if k == K.assign && life_type(st, (node as Assign).v).k == K.tfunc { st.given += written }
        }
        node_each_child(node, (child: Node) => life_walk(st, child));
        if types.is_unit_lit(st.cu, node) { return }
        if (k == K.array || k == K.arrrep || k == K.rec || k == K.map || k == K.setlit || k == K.bstr || k == K.bignum || k == K.slice) {
            life_alloc(st, node, "this allocation");
        } else if (k == K.cast || k == K.convert) {
            let conv = node as Narrow;
            if (escape.conversion_alloc(st.cu, conv)) { life_alloc(st, node, "this conversion"); };
        } else if (k == K.bin || k == K.un) {
            if (k == K.un) {
                let u = node as Un;
                if (u.op == "try" || u.op == "defer") { return; };
            };
            if (life_ref(life_type(st, node))) { life_alloc(st, node, "this allocating expression"); };
            if (k == K.bin) {
                let b = node as Bin;
                if ((life_type(st, b.l).k == K.tbigint) != (life_type(st, b.r).k == K.tbigint)) { life_alloc(st, node, "this bigint promotion"); };
                if (b.op == "in" && life_type(st, b.r).k == K.tstr) { life_alloc(st, node, "this string membership test"); };
            };
        } else if (k == K.incdec) {
            let a = node as IncDec;
            if (life_type(st, a.tgt).k == K.tbigint) { life_alloc(st, node, "this bigint increment"); };
        } else if (k == K.opassign) {
            let a = node as OpAssign;
            let t = life_type(st, a.tgt);
            // Array buffers double their capacity: all obsolete buffers
            // together are bounded by the live capacity. They need no GC,
            // but still allocate for strict noalloc.
            if (t.k == K.tarr || t.k == K.tarrfix) { life_raw_alloc(st, node, "this array append"); }
            else if (life_ref(t)) { life_alloc(st, node, "this growing or copying assignment"); };
        } else if (k == K.idxassign) {
            let a = node as IdxAssign;
            if (life_type(st, a.arr).k == K.tmap) { life_alloc(st, node, "this map insertion"); };
        } else if (k == K.index) {
            let a = node as Index;
            if (life_type(st, a.arr).k == K.tmap) { life_alloc(st, node, "this map read's option box"); };
        } else if (k == K.id) {
            if (life_type(st, node).k == K.tfunc) {
                let l = node as Leaf;
                st.values += l.v;
                if (types.bind_kind(l.v) == "func") {
                    life_alloc(st, node, "this function value");
                } else if (len(life_owned) == 0 || !(node.eid in life_owned)) {
                    life_use(st, node, "", L_ALLOC, "this function value");
                };
            };
        };
    };
};

def life_call(st: LifeSt, c: Call) -> void {
    let callee = c.callee;
    let name = if (callee.k == K.id) { let l = callee as Leaf; l.v } else { "" };
    if (name == "region$" || name == "region$auto" || name == "heap$") {
        if (name == "region$") { life_raw_alloc(st, c, "this region block"); };
        let regions = st.regions;
        let heap = st.heap;
        let process = st.process;
        st.process = process || (st.cur == 0 && escape.esc_process_region(c));
        st.regions = if (name == "heap$") { 0 } else { regions + 1 };
        st.heap = if (name == "heap$") { true } else { false };
        life_list(st, c.args);
        st.regions = regions;
        st.heap = heap;
        st.process = process;
        return;
    };
    if (len(name) > 0) {
        st.calls += { name: if (name == "self") { st.fns[st.cur].name } else { name }, args: c.args };
    };
    let direct_cb = false;
    if (callee.k == K.dot && len(c.args) > 0) {
        let dd = callee as Dot;
        let dt = life_type(st, dd.obj);
        if ((dt.k == K.tarr || dt.k == K.tarrfix) && dd.key in ["foreach", "all", "some", "reduce", "map", "filter", "find", "sort", "sorted"]) {
            let a0 = c.args[0];
            if (a0.k == K.func || (a0.k == K.id && life_type(st, a0).k == K.tfunc)) { direct_cb = true; };
        };
    };
    if (direct_cb) {
        let a0 = c.args[0];
        if (a0.k == K.func) {
            life_fn(st, a0 as Func, life_lambda(a0));
            st.values += life_lambda(a0);
        } else if (a0.k == K.id) {
            st.values += (a0 as Leaf).v;
        };
        for ai in 1..len(c.args) { life_walk(st, c.args[ai]); };
    } else if (len(c.order) == 0) { life_list(st, c.args); }
    else { foreach (slot in c.order) { life_walk(st, c.args[slot]); }; };
    if name.starts_with("str$") {
        if name == "str$dup" { life_alloc(st, c, "this borrowed string's copy") }
        else if name == "str$keep" { life_alloc(st, c, "this string") }
        return
    }
    if (callee.k == K.dot) {
        let d = callee as Dot;
        life_walk(st, d.obj);
        let t = life_type(st, d.obj);
        if (t.k == K.tstr) {
            // Scalar string methods can hide work (KMP's failure array).
            if (life_ref(life_type(st, c)) || d.key == "count" || d.key == "contains" || d.key == "index_of" || d.key == "last_index_of") {
                life_alloc(st, c, "the string method '" + d.key + "'");
            };
        } else if (t.k == K.tarr || t.k == K.tarrfix) {
            let unboxed_opt = (d.key in ["pop", "shift", "deq", "peek"]) && c.eid != 0 && (c.eid in life_unboxed);
            let in_place = unboxed_opt || (d.key in ["remove", "index", "foreach", "all", "some", "reduce", "sort"]);
            let grows = d.key in ["push", "enq", "unshift", "insert"];
            if (grows) { life_raw_alloc(st, c, "the array method '" + d.key + "'"); }
            else if (!in_place) { life_alloc(st, c, "the array method '" + d.key + "'"); }
            else if (!unboxed_opt && !(d.key in ["remove", "foreach", "all", "some", "reduce", "index"])) {
                if (len(life_owned) == 0 || !(c.eid in life_owned)) { life_use(st, c, "", L_ALLOC, "the array method '" + d.key + "'"); };
            };
            if (d.key == "remove" && len(c.args) == 2) { life_alloc(st, c, "this removed array"); };
            // Callbacks can run once per element, even if the result is scalar.
            foreach (a in c.args) {
                if (life_type(st, a).k == K.tfunc || a.k == K.func) {
                    life_callback(st, a, c, true);
                    let elem = if (t.k == K.tarr) { let ar = t as TOf; ar.of } else { let ar = t as TFix; ar.of };
                    let actual: [Type] = [elem, { k: K.tlong }];
                    if (d.key == "sort" || d.key == "sorted") { actual = [elem, elem]; };
                    if (d.key == "reduce" && len(c.args) > 1) { actual = [life_type(st, c.args[1]), elem]; };
                    life_callback_args(st, a, actual, c);
                    if (d.key == "reduce") {
                        let ft = life_type(st, a);
                        if (a.k == K.func) {
                            let f = a as Func;
                            ft = { k: K.tfunc, args: f.ptypes, ret: f.ret, eff: f.eff };
                        };
                        if (ft.k == K.tfunc && types.alloc_conversion((ft as TFunc).ret, life_type(st, c), false)) {
                            let old = st.loops;
                            st.loops = old + 1;
                            life_alloc(st, c, "this reduce accumulator's conversion");
                            st.loops = old;
                        };
                    };
                };
            };
        } else if (t.k == K.tmap || t.k == K.tset) {
            if (d.key in ["len", "is_empty", "has", "clear"]) {
                // In-place or read-only map/set methods allocate nothing.
            } else {
                life_alloc(st, c, "the map method '" + d.key + "'");
            };
        } else {
            let ct = life_type(st, callee);
            let ok = ct.k == K.tfunc && ((ct as TFunc).eff & parser.P_NOALLOC) != 0;
            life_use(st, c, "", if (ok) { 0 } else { L_UNKNOWN | L_RAW_ALLOC }, "this call through a function value");
            if (ok) { st.uses[len(st.uses) - 1].noalloc = true; };
        };
    } else if (callee.k == K.func) {
        life_walk(st, callee);
        life_callback(st, callee, c, false);
    } else if (len(name) == 0) {
        life_walk(st, callee);
        let ct = life_type(st, callee);
        let ok = ct.k == K.tfunc && ((ct as TFunc).eff & parser.P_NOALLOC) != 0;
        life_use(st, c, "", if (ok) { 0 } else { L_UNKNOWN | L_RAW_ALLOC }, "this call through a function value");
        if (ok) { st.uses[len(st.uses) - 1].noalloc = true; };
    } else if (name == "self") {
        life_use(st, c, st.fns[st.cur].name, 0, "this recursive call");
    } else if (types.bind_kind(name) == "intrinsic" || types.bind_kind(name) == "") {
        if (name == "spawn" || name == "fork") {
            if (name == "spawn") { life_use(st, c, "", L_THREAD | L_RAW_ALLOC, "this thread"); };
            foreach (a in c.args) { life_callback(st, a, c, false); };
        }
        else if (name == "lock" || (name == "join" && len(c.args) == 1)) {
            foreach (a in c.args) {
                if (a.k == K.func || life_type(st, a).k == K.tfunc) { life_callback(st, a, c, false); };
            };
        } else if (name == "jmp_at") { life_use(st, c, "", L_UNKNOWN | L_RAW_ALLOC, "this indirect jump"); }
        else if (name == "os_call" || name == "syscall") {
            // Raw pointers and OS resources have an explicit lifetime API;
            // they are not objects managed by the Y allocator.
        } else if (name == "push" || name == "prepend") {
            life_raw_alloc(st, c, "the call to '" + name + "'");
        } else if (name == "mutex" || name == "sem" || name == "input" || name == "readline"
            || name == "#fmt" || name == "some" || name == "range" || name == "keys" || name == "values"
            || name == "bytes" || name == "from_bytes" || name == "join" || name == "split" || name == "chr" || name == "trim"
            || name == "index_of" || name == "last_index_of") {
            life_alloc(st, c, "the call to '" + name + "'");
        } else if (parser.output_name(name)) {
            foreach (a in c.args) {
                let t = life_type(st, a);
                if (types.output_alloc(name, t)) {
                    life_alloc(st, c, "this value's formatting");
                };
            };
        } else if (name == "opt$val") {
            if (len(c.args) > 0) {
                let at = life_type(st, c.args[0]);
                if (at.k != K.topt && at.k != K.tvoid) {
                    life_alloc(st, c, "this optional chain");
                };
            };
        } else if (life_ref(life_type(st, c)) && name != "unwrap" && name != "argv" && name != "ptr_from") {
            life_alloc(st, c, "the call to '" + name + "'");
        };
    } else if (types.bind_kind(name) != "func") {
        // Call through a function value (parameter, local or global): counts as
        // allocating for noalloc unless its static type promises noalloc.
        let ct = life_type(st, callee);
        let ok = ct.k == K.tfunc && ((ct as TFunc).eff & parser.P_NOALLOC) != 0;
        if (ok) {
            life_use(st, c, "", 0, "the call to '" + life_disp(name) + "'");
            st.uses[len(st.uses) - 1].noalloc = true;
        } else {
            life_use(st, c, name, L_RAW_ALLOC, "the call to '" + life_disp(name) + "'");
        };
    } else {
        let t = parser.nameix_get(st.ix, name);
        let calls = t > 0 && t <= st.imports ? st.fns[t].bits & (L_CALLS | L_EACH) : 0;
        if calls != 0 {
            foreach (a in c.args) {
                if a.k == K.func || life_type(st, a).k == K.tfunc { life_callback(st, a, c, (calls & L_EACH) != 0) }
            }
        }
        life_use(st, c, name, 0, "the call to '" + life_disp(name) + "'");
        if calls != 0 { st.uses[len(st.uses) - 1].seen = SEEN }
    };
};

// Propagate the effects of actual callbacks into function parameters. A function
// used as a value can receive unseen arguments, so its callback parameters remain
// unknown. A unit's callers are not all here either: its functions say that they
// call their callbacks, and each importer adds what it passes (life_call).
def life_bind_callbacks(st: LifeSt, at: Node) -> void {
    let nf = len(st.fns);
    let owners: [long] = [];
    let supplied: [bool] = [];
    for fi in 0..nf {
        foreach (p in st.fns[fi].params) {
            if (len(p) > 0 && parser.nameix_get(st.ix, p) < 0) {
                parser.nameix_put(st.ix, p, len(st.fns));
                st.fns += { name: p, bits: st.closed ? 0 : L_CALLS, body: false, params: [], eff: 0, line: 0, col: 0 };
                owners += fi;
                supplied += false;
            };
        };
    };
    foreach (c in st.calls) {
        let t = parser.nameix_get(st.ix, c.name);
        if (t >= 0 && t < nf) {
            let ps = st.fns[t].params;
            for pi in 0..len(ps) {
                if (len(ps[pi]) > 0) {
                    let p = parser.nameix_get(st.ix, ps[pi]);
                    st.cur = p;
                    let a = if (pi < len(c.args)) { c.args[pi] } else { at };
                    let name = if (pi >= len(c.args)) { "" } else if (a.k == K.func) { life_lambda(a) }
                        else if (a.k == K.id) { let l = a as Leaf; l.v } else { "" };
                    life_use(st, at, name, if (len(name) == 0) { L_UNKNOWN } else { 0 }, "this callback argument");
                    supplied[p - nf] = true;
                };
            };
        };
    };
    let exposed: [bool] = [];
    for fi in 0..nf { exposed += false; };
    foreach (name in st.values) {
        let fi = parser.nameix_get(st.ix, name);
        if (fi >= 0 && fi < nf) { exposed[fi] = true; };
    };
    for pi in 0..len(owners) {
        if ((st.closed && !supplied[pi]) || exposed[owners[pi]]) { st.fns[nf + pi].bits |= L_UNKNOWN; };
    };
    st.cur = 0;
};

def life_disp(name: str) -> str {
    let key = parser.method_key(name);
    if (key != "") { return key; };
    let p = index_of(name, "$");
    if (p < 0) { name } else { name[:p] }
};

def life_map(bits: long, u: LifeUse, recursive: bool) -> long {
    let b = bits;
    let raw = if (u.noalloc) { 0 } else { bits & L_RAW_ALLOC };
    if (u.noalloc) { b = b & ~L_RAW_ALLOC; };
    if u.seen != 0 {
        if u.seen == UNSEEN { b |= L_UNKNOWN; if (!u.noalloc) { raw = L_RAW_ALLOC; }; }
        b &= ~(L_CALLS | L_EACH)
    }
    if (u.process) { return (b & (L_THREAD | L_UNKNOWN)) | raw; };
    if (u.region) { b = b & ~(L_ALLOC | L_REPEAT | L_LOOP); };
    if (u.heap) {
        if ((b & L_ALLOC) != 0) { b = b | L_HEAP; };
        if ((b & L_REPEAT) != 0) { b = b | L_HREPEAT; };
        if (b & L_CALLS) != 0 { b |= L_UNKNOWN }
        b = b & ~(L_ALLOC | L_REPEAT);
    };
    if (u.repeat || recursive) {
        if (u.repeat && (b & (L_ALLOC | L_HEAP)) != 0) { b = b | L_LOOP; };
        if ((b & L_ALLOC) != 0) { b = b | L_REPEAT; };
        if ((b & L_HEAP) != 0) { b = b | L_HREPEAT; };
        if (b & L_CALLS) != 0 { b |= L_EACH }
    };
    b | raw
};

// An old pack must never silently make an unknown call safe.
// The first six fields remain escape.y's format.
def life_decode(s: str) -> long {
    let p = split(s, "\t");
    if (len(p) >= 9 && p[6] == escape.FX_VERSION) { life_num(p[7]) } else { L_UNKNOWN | L_RAW_ALLOC }
};

def life_decode_init(s: str) -> long {
    let parts = split(s, "\t");
    if (len(parts) >= 9 && parts[6] == escape.FX_VERSION) { life_num(parts[8]) } else { L_UNKNOWN }
};

def life_num(s: str) -> long {
    let n = s to long;
    if (n == none) { L_UNKNOWN } else { unwrap(n) }
};

// Follow only edges that can contribute an offending effect. The mask is
// propagated backwards through region, heap and repetition boundaries.
type LifeStep = { fn: long, mask: long, path: str };
// Package effects retain a source witness for each independent cause.
// A caller can discharge allocation effects while still propagating spawn.
type LifeGraph = { origin: Origin, targets: [long], cyc: [bool], imported: [str], edges: [[long]] };
let life_graph: LifeGraph? = none;

def life_witness(st: LifeSt, graph: LifeGraph, target: long, mask: long) -> str {
    let queue: [LifeStep] = [{ fn: target, mask: mask, path: "" }];
    let seen: [long] = [];
    let index = 0;
    let best = "";
    let distance = 9223372036854775807;
    while (index < len(queue)) {
        let step = queue[index];
        index++;
        let key = step.fn * 2048 + step.mask;
        if (key in seen) { continue; };
        seen += key;
        let depth = step.path.count(" → ");
        if (depth >= distance) { continue; };
        if (step.fn > 0 && step.fn <= len(graph.imported)) {
            let fields = graph.imported[step.fn - 1].split("\t");
            let bit = 1;
            for j in 9..len(fields) {
                if ((step.mask & bit) != 0 && fields[j] != "") {
                    let candidate = step.path + fields[j];
                    let size = candidate.count(" → ");
                    if (size < distance) { best = candidate; distance = size; };
                };
                bit *= 2;
            };
        };
        foreach (i in graph.edges[step.fn]) {
            let u = st.uses[i];
            let t = graph.targets[i];
            let bits = if (t >= 0) { st.fns[t].bits | u.bits } else if (u.name != "") { L_UNKNOWN | L_RAW_ALLOC | u.bits } else { u.bits };
            let next = life_inputs(u, graph.cyc[u.from], step.mask) & bits;
            if (next == 0) { continue; };
            let direct_raw = (step.mask & L_RAW_ALLOC) != 0 && (u.bits & L_RAW_ALLOC) != 0;
            let label = if (!direct_raw && u.name != "") { life_disp(u.name) } else if ((u.bits & L_THREAD) != 0) { "spawn" } else { u.what };
            if (!direct_raw && t >= 0 && (st.fns[t].body || (t > 0 && t <= len(graph.imported)))) {
                queue += { fn: t, mask: next, path: step.path + label + " → " };
            } else {
                best = step.path + label + " at " + origin_at(graph.origin, u.line, false) + ":" + u.col as str;
                distance = depth;
                break;
            };
        };
    };
    best
};

def life_cause(st: LifeSt, graph: LifeGraph, root: LifeUse, target: long, bad: long) -> str {
    if (target < 0) { return if ((root.bits & L_THREAD) != 0) { "spawn" } else { root.what }; };
    let path = life_disp(root.name);
    let more = life_witness(st, graph, target, life_inputs(root, false, bad));
    // A function literal has no name to start the path with.
    if (path == "") { more } else if (more == "") { path } else { path + " → " + more }
};

def life_inputs(u: LifeUse, recursive: bool, mask: long) -> long {
    let result = 0;
    let bit = 1;
    while (bit <= L_RAW_ALLOC) {
        if ((life_map(bit, u, recursive) & mask) != 0) { result = result | bit; };
        bit *= 2;
    };
    result
};

def life_analyze(cu: CheckedUnit, origin: Origin, stmts: [Node], names: [str], fx: [str], import_inits: [str], checked: bool, overrides: bool, closed: bool) -> [Diag] {
    let st: LifeSt = { cu, fns: [{ name: "", bits: 0, body: false, params: [], eff: 0, line: 0, col: 0 }], ix: parser.nameix_new(256), uses: [], calls: [], values: [], aliases: {}, given: [], imports: 0, cur: 0, loops: 0, regions: 0, heap: false, process: false, closed: closed };
    st.imports = len(names);
    life_init = 0;
    foreach (summary in import_inits) { life_init = life_init | life_decode_init(summary); };
    for i in 0..len(names) {
        parser.nameix_put(st.ix, names[i], len(st.fns));
        st.fns += { name: names[i], bits: life_decode(fx[i]), body: false, params: [], eff: 0, line: 0, col: 0 };
        life_init = life_init | life_decode_init(fx[i]);
    };
    life_list(st, stmts);
    for name in st.aliases {
        let target = st.aliases[name]!;
        if target == "" { continue }
        let fi = parser.nameix_get(st.ix, target);
        if fi >= 0 { parser.nameix_put(st.ix, name, fi) }
    }
    if (len(stmts) > 0) { life_bind_callbacks(st, stmts[0]); };
    foreach (name in st.given) {
        let fi = parser.nameix_get(st.ix, name);
        if fi >= 0 { st.fns[fi].bits |= L_UNKNOWN }
    }
    if (overrides) {
        // A reserved y_ body may replace a runtime call hidden in an
        // intrinsic or another packed unit. Treat its invocation as repeated
        // rather than trusting the replaced primitive's allocation contract.
        for fi in len(names) + 1..len(st.fns) {
            let f = st.fns[fi];
            if (f.body && f.name[:2] == "y_" && len(stmts) > 0) {
                st.loops = 1;
                life_use(st, stmts[0], f.name, 0, "the runtime replacement '" + life_disp(f.name) + "'");
                st.loops = 0;
            };
        };
    };
    let outs: [[long]] = [];
    for i in 0..len(st.fns) { let a: [long] = []; outs += a; };
    let targets: [long] = [];
    foreach (u in st.uses) {
        let t = if (len(u.name) > 0) { parser.nameix_get(st.ix, u.name) } else { -1 };
        targets += t;
        if (t >= 0) { outs[u.from] += t; };
        if u.seen == 0 && t > 0 && t <= st.imports && (st.fns[t].bits & L_CALLS) != 0 { u.seen = UNSEEN }
    };
    let cyc = lint.heap_sccs(outs);
    let edges: [[long]] = [];
    for i in 0..len(st.fns) { edges += [[]]; };
    for i in 0..len(st.uses) { edges[st.uses[i].from] += i; };
    let graph: LifeGraph = { origin: origin, targets: targets, cyc: cyc, imported: fx, edges: edges };
    life_graph = some(graph);
    // Monotone bit sets: work backwards through the caller graph.
    let rev: [[long]] = [];
    let queue: [long] = [];
    let queued: [bool] = [];
    for i in 0..len(st.fns) { let a: [long] = []; rev += a; queue += i; queued += true; };
    for i in 0..len(st.uses) { if (targets[i] >= 0) { rev[targets[i]] += i; }; };
    // Seed each caller with its own sites, then revisit its callers on change.
    for i in 0..len(st.uses) {
        let u = st.uses[i];
        if (targets[i] < 0) {
            let b = if (len(u.name) > 0) { L_UNKNOWN | L_RAW_ALLOC } else { u.bits };
            st.fns[u.from].bits = st.fns[u.from].bits | life_map(b, u, cyc[u.from]);
        } else if (u.bits != 0) {
            st.fns[u.from].bits = st.fns[u.from].bits | life_map(u.bits, u, cyc[u.from]);
        };
    };
    let qi = 0;
    while (qi < len(queue)) {
        let t = queue[qi];
        qi++;
        queued[t] = false;
        foreach (i in rev[t]) {
            let u = st.uses[i];
            let f = st.fns[u.from];
            let b = f.bits | life_map(st.fns[t].bits, u, cyc[u.from]);
            if (b != f.bits) {
                f.bits = b;
                if (!queued[u.from]) { queued[u.from] = true; queue += u.from; };
            };
        };
    };
    let errors: [Diag] = [];
    foreach (u in st.uses) {
        if (u.from == 0 && (checked || u.process)) {
            let t = if (len(u.name) > 0) { parser.nameix_get(st.ix, u.name) } else { -1 };
            let bits = if (t >= 0) { st.fns[t].bits } else if (len(u.name) > 0) { L_UNKNOWN } else { u.bits };
            if ((life_map(bits, u, false) & L_BAD) != 0) {
                let bad = life_map(bits, u, false) & L_BAD;
                let cause = life_cause(st, graph, u, t, bad);
                let msg = "lifetime: cannot prove reclamation for " + u.what;
                if (cause != "") { msg += "\n  " + cause; };
                if ((bad & L_THREAD) != 0) { msg += "\n  spawned threads may outlive their enclosing region"; }
                else { msg += "\n  " + life_effects(bad); };
                if (u.process) { msg += "\nhelp: move this operation outside the region"; }
                else { msg += "\nhelp: compile without --gc=never"; };
                errors += err_at(msg, u.line, u.col, "Y103");
            };
        };
    };
    if (checked) {
        if ((life_init & L_BAD) != 0) {
            errors += err_at("lifetime: cannot prove reclamation for an imported initializer (rebuild old packs); compile without --gc=never", 1, 1, "Y103");
        };
    };
    // Verify declared function promises (e.g. `noalloc`), in every --gc mode.
    for fi in 1..len(st.fns) {
        let f = st.fns[fi];
        if (!f.body || (f.eff & parser.P_NOALLOC) == 0) { continue; };
        if ((f.bits & L_RAW_ALLOC) == 0) { continue; };
        let who = if (f.name.starts_with("$life$")) { "this function" } else { "'" + life_disp(f.name) + "'" };
        let reported = false;
        foreach (ei in edges[fi]) {
            let u = st.uses[ei];
            let t = targets[ei];
            if (t == fi && (u.bits & L_RAW_ALLOC) == 0) { continue; };
            let u_bits = if (t >= 0) { st.fns[t].bits | u.bits } else if (len(u.name) > 0) { L_UNKNOWN | L_RAW_ALLOC | u.bits } else { u.bits };
            if ((life_map(u_bits, u, cyc[fi]) & L_RAW_ALLOC) == 0) { continue; };
            let msg = "";
            if ((u.bits & L_RAW_ALLOC) == 0 && len(u.name) > 0) {
                msg = who + " is noalloc, but calls '" + life_disp(u.name) + "', which allocates";
                if (t >= 0) {
                    let more = life_witness(st, graph, t, L_RAW_ALLOC);
                    if (more != "") { msg += "\n  " + life_disp(u.name) + " → " + more; };
                };
            } else if ((u.bits & L_RAW_ALLOC) != 0 && len(u.name) > 0) {
                msg = who + " is noalloc, but calls through '" + life_disp(u.name) + "', whose type is not noalloc";
            } else {
                msg = who + " is noalloc, but allocates (" + u.what + ")";
            };
            errors += err_at(msg, u.line, u.col, "Y103");
            reported = true;
            break;
        };
        if (!reported) {
            errors += err_at(who + " is noalloc, but allocates", f.line, f.col, "Y103");
        };
    };
    foreach (pc in facts.checked_promises(cu)) {
        if ((pc.eff & parser.P_NOALLOC) == 0) { continue; };
        let fi = parser.nameix_get(st.ix, pc.name);
        if (fi < 0 || (st.fns[fi].bits & L_RAW_ALLOC) != 0) {
            let msg = "'" + life_disp(pc.name) + "' allocates, so it does not satisfy noalloc";
            if (fi >= 0) {
                let more = life_witness(st, graph, fi, L_RAW_ALLOC);
                if (more != "") { msg += "\n  " + life_disp(pc.name) + " → " + more; };
            };
            errors += err_at(msg, pc.line, pc.col, "Y103");
        };
    };
    life_init = life_init | st.fns[0].bits;
    life_state = st;
    errors
};

def life_export(name: str) -> str {
    let i = parser.nameix_get(life_state.ix, name);
    let bits = if (i >= 0) { life_state.fns[i].bits } else { L_UNKNOWN | L_RAW_ALLOC };
    let summary = "\t" + escape.FX_VERSION + "\t" + bits as str + "\t" + life_init as str;
    if (i >= 0 && bits != 0 && life_graph != none) {
        let bit = 1;
        while (bit <= L_RAW_ALLOC && bit <= bits) {
            summary += "\t";
            if ((bits & bit) != 0 && (bit <= L_UNKNOWN || bit == L_RAW_ALLOC)) {
                summary += life_witness(life_state, life_graph!, i, bit).replace("\t", " ").replace("\n", " ");
            };
            bit *= 2;
        };
    };
    summary
};

def life_promises(name: str) -> long {
    let i = parser.nameix_get(life_state.ix, name);
    if (i < 0) { return 0; };
    if ((life_state.fns[i].bits & L_RAW_ALLOC) == 0) { parser.P_NOALLOC } else { 0 }
};

def life_fn_promises() -> [PromiseCheck] {
    let out: [PromiseCheck] = [];
    let st = life_state;
    for i in 1..len(st.fns) {
        let f = st.fns[i];
        if (!f.body || f.line <= 0) { continue; };
        let eff = if ((f.bits & L_RAW_ALLOC) == 0) { parser.P_NOALLOC } else { 0 };
        if (eff != 0) { out += { name: f.name, eff: eff, line: f.line, col: f.col }; };
    };
    out
};

// Includes imported initializers and the transitive effects of the entry
// point. The linker can use the same proof as the checked build.
def life_proven() -> bool { (life_init & L_BAD) == 0 }

// Only introduce call regions along paths that can actually repeat
// outside a region. An exported function may also have unseen callers.
def life_scratch() -> NameIx {
    let st = life_state;
    let graph = life_graph!;
    let names = parser.nameix_new(64);
    let queue: [long] = [];
    // 0 unseen, 1 reached once, 2 reached on a repeating path. A
    // recursive component called only inside a loop region is covered.
    let visits: [long] = [];
    for i in 0..len(st.fns) {
        visits += st.closed ? 0 : 2;
        if !st.closed { queue += i }
    }
    if st.closed { visits[0] = 1; queue += 0 }
    let head = 0;
    while head < len(queue) {
        let i = queue[head];
        head++;
        let f = st.fns[i];
        if visits[i] == 2 && (f.bits & (L_ALLOC | L_LOOP)) == L_ALLOC {
            parser.nameix_put(names, f.name, i)
        }
        for edge in graph.edges[i] {
            let t = graph.targets[edge];
            let u = st.uses[edge];
            if t < 0 || u.region || visits[t] == 2 { continue }
            let count = u.repeat || graph.cyc[t] ? 2 : visits[i];
            if count > visits[t] { visits[t] = count; queue += t }
        }
    }
    names
}

def life_effects(bits: long) -> str {
    let names: [str] = [];
    if ((bits & L_ALLOC) != 0) { names += "allocation"; };
    if ((bits & L_HEAP) != 0) { names += "heap allocation"; };
    if ((bits & L_REPEAT) != 0) { names += "repeated allocation"; };
    if ((bits & L_HREPEAT) != 0) { names += "repeated heap allocation"; };
    if ((bits & L_THREAD) != 0) { names += "thread escape"; };
    if ((bits & L_UNKNOWN) != 0) { names += "unknown effect"; };
    if ((bits & L_LOOP) != 0) { names += "allocating loop"; };
    join(names, ", ")
};

def life_dump(origin: Origin) -> void {
    let st = life_state;
    foreach (u in st.uses) {
        region {
            let caller = if (u.from == 0) { "<top level>" } else { life_disp(st.fns[u.from].name) };
            let t = if (u.name == "") { -1 } else { parser.nameix_get(st.ix, u.name) };
            let bits = if (t >= 0) { st.fns[t].bits } else if (u.name != "") { L_UNKNOWN } else { u.bits };
            let eff_txt = life_effects(bits);
            if (eff_txt != "") {
                let scope = if (u.process) { " [process region]" } else if (u.region) { " [region]" } else if (u.heap) { " [heap]" } else { "" };
                print(origin_at(origin, u.line, false) + ":" + u.col as str + ": " + caller + ": " + u.what + ": " + eff_txt + scope + "\n");
            };
        }
    };
    for i in 1..len(st.fns) {
        let f = st.fns[i];
        if (!f.body || f.name.starts_with("$life$") || f.line <= 0) { continue; };
        let pw = parser.promise_words(if ((f.bits & L_RAW_ALLOC) == 0) { parser.P_NOALLOC } else { 0 });
        if (pw != "") {
            print(origin_at(origin, f.line, false) + ":" + f.col as str + ": " + life_disp(f.name) + ": " + pw + "\n");
        };
    };
};

export { life_own, life_analyze, life_export, life_proven, life_scratch, life_dump, life_promises, life_fn_promises };
