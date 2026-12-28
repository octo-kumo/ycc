// Lower one compute workgroup to ordinary Y. No worker waits at a barrier:
// a phase visits all its lanes before the next phase starts. Groups have
// independent frames. Shared storage and live lane values are fixed arrays.
import tags from "./tags.y";
import parser from "./parser.y";

export { KernelSite, group_type, program_type, lower }

type KernelSite = { arg: Node, mode: str, name: str, size: [long] }

// Keep this structural ABI in step with gpu_types.y. Scalar arguments occupy
// one element; array arguments alias the device's typed backing array.
def group_type() -> TFunc {
    let word: Type = { k: K.tlong }
    let kinds: [Type] = [{k: K.tf32}, {k: K.tint, w: 4, sg: true, be: false},
        {k: K.tint, w: 4, sg: false, be: false}, word, {k: K.tfloat}, {k: K.tbool}]
    let fields: [Field] = []
    for i, name in ["floats", "signed", "unsigned", "wide", "doubles", "flags"] {
        fields += { name, typ: { k: K.tarr, of: kinds[i] }, opt: false }
    }
    let inputs: Type = { k: K.tarr, of: { k: K.trec, fields } }
    { k: K.tfunc, args: [word, word, word, inputs], ret: { k: K.tvoid }, eff: 0 }
}

def program_type() -> Type {
    { k: K.trec, fields: [{ name: "raw", opt: false, typ: { k: K.tstr } },
        { name: "group", opt: false, typ: group_type() }] }
}

type Group = {
    site: KernelSite, work: str, lanes: long, lane: str, serial: long,
    locals: {str => bool}, written: {str => bool}, uniform: {str => bool},
    saved: {str => bool}, decls: [Node], problem: Node?, sync: bool,
    binding: {str => Type}, bytes: long
}

def reject(g: Group, at: Node, msg: str) -> void {
    if g.problem == none {
        let error: Node = {eid: 0, k: K.err, line: at.line, col: at.col, msg}
        g.problem = some(error)
    }
}

def ident(at: Node, v: str) -> Node { { eid: 0, k: K.id, v, line: at.line, col: at.col } }
def num(at: Node, n: long) -> Node { { eid: 0, k: K.num, v: n as str, line: at.line, col: at.col } }
def binary(l: Node, op: str, r: Node) -> Node { { eid: 0, k: K.bin, l, op, r, line: l.line, col: l.col } }
def index(a: Node, i: Node) -> Node { { eid: 0, k: K.index, arr: a, idx: i, line: a.line, col: a.col } }
def lane_store(a: Node, i: Node, v: Node) -> Node { { eid: 0, k: K.idxassign, arr: a, idx: i, v, line: v.line, col: v.col } }
def call(fn: Node, args: [Node]) -> Node {
    { eid: 0, k: K.call, callee: fn, args, names: [], order: [], line: fn.line, col: fn.col }
}
def block(at: Node, stmts: [Node]) -> Node { { eid: 0, k: K.block, stmts, line: at.line, col: at.col } }
def local(at: Node, name: str, typ: Type, v: Node) -> Node {
    { eid: 0, k: K.decl, kind: "let", name, typ, v, line: at.line, col: at.col, nline: at.line, ncol: at.col }
}
def name_of(g: Group, name: str) -> str { g.site.name + "$" + name }

def work_op(g: Group, n: Node) -> str {
    if n.k != K.call { return "" }
    let callee = (n as Call).callee
    if callee.k != K.dot { return "" }
    let dot = callee as Dot
    if dot.obj.k != K.id || (dot.obj as Leaf).v != g.work { return "" }
    dot.key
}

def has_barrier(g: Group, n: Node) -> bool {
    work_op(g, n) == "barrier" || node_any_child(n, child => has_barrier(g, child))
}

def collect(g: Group, n: Node) -> void {
    if n.k == K.decl { g.locals[(n as Decl).name] = true }
    if n.k == K.forrange { g.locals[(n as ForRange).name] = true }
    if n.k == K.assign { g.written[(n as Assign).name] = true }
    if n.k == K.opassign || n.k == K.incdec {
        let target = n.k == K.opassign ? (n as OpAssign).tgt : (n as IncDec).tgt
        if target.k == K.id { g.written[(target as Leaf).v] = true }
    }
    if n.k == K.ret && g.sync { reject(g, n, "an early return may skip a workgroup barrier") }
    if n.k in [K.kw_break, K.kw_continue] && g.sync {
        reject(g, n, "break and continue are not supported in kernels with workgroup barriers")
    }
    node_each_child(n, child => collect(g, child))
}

// Only scalar inputs, constants, group coordinates and expressions derived
// from them may determine how often the whole group crosses a barrier.
def uniform(g: Group, n: Node) -> bool {
    if n.k == K.id {
        let name = (n as Leaf).v
        return !(name in g.written) && (name in g.uniform || !(name in g.locals))
    }
    if n.k == K.call {
        let key = work_op(g, n)
        if key.starts_with("group_") || key.starts_with("size_") { return true }
        let c = n as Call
        return c.callee.k == K.id && (c.callee as Leaf).v == "len" && len(c.args) == 1 && c.args[0].k == K.id
    }
    n.k in [K.num, K.bool, K.char, K.un, K.bin, K.cast, K.convert] && !node_any_child(n, child => !uniform(g, child))
}

def group_scratch(g: Group, at: Node, name: str, elem: Type, count: long) -> void {
    if !(elem.k in [K.tf32, K.tfloat, K.tlong, K.tint, K.tbool, K.tbyte]) {
        reject(g, at, "only scalar lane values can live across a workgroup barrier")
        return
    }
    g.bytes += 32 + count * 8
    if g.bytes > 524288 { reject(g, at, "workgroup scratch exceeds the CPU frame limit"); return }
    let zero: Node = num(at, 0)
    if elem.k == K.tf32 || elem.k == K.tfloat {
        zero = {eid: 0, k: K.num, v: elem.k == K.tf32 ? "0.0f" : "0.0", line: at.line, col: at.col}
    } else if elem.k == K.tbool {
        zero = {eid: 0, k: K.bool, v: "false", line: at.line, col: at.col}
    }
    let rep: Node = { eid: 0, k: K.arrrep, v: zero, n: count, line: at.line, col: at.col }
    g.decls += local(at, name_of(g, name), { k: K.tarrfix, of: elem, n: count }, rep)
}

def lane(g: Group, at: Node) -> Node { g.lane == "" ? num(at, 0) : ident(at, g.lane) }
def coord(g: Group, at: Node, key: str) -> Node {
    let axis = key[len(key) - 1:]
    let dim = axis == "x" ? 0 : axis == "y" ? 1 : 2
    let size = g.site.size
    if key.starts_with("size_") { return num(at, size[dim]) }
    let group = ident(at, name_of(g, axis))
    if key.starts_with("group_") { return group }
    let id = lane(g, at)
    if dim > 0 { id = binary(id, "/", num(at, dim == 1 ? size[0] : size[0] * size[1])) }
    id = binary(id, "%", num(at, size[dim]))
    if key.starts_with("local_") { return id }
    binary(binary(group, "*", num(at, size[dim])), "+", id)
}

def rewrite(g: Group, n: Node, loops: long = 0) -> Node {
    let key = work_op(g, n)
    if key != "" {
        if key.starts_with("shared_") { reject(g, n, "shared storage must be a top-level kernel local") }
        if key == "barrier" { reject(g, n, "workgroup barrier must be unconditional or in a uniform range loop") }
        return coord(g, n, key)
    }
    if n.k == K.id {
        let name = (n as Leaf).v
        if !(name in g.locals) { return n }
        let v = ident(n, name_of(g, name))
        return name in g.saved ? index(v, lane(g, n)) : v
    }
    if n.k == K.ret {
        if loops > 0 { reject(g, n, "return from a nested kernel loop is not supported") }
        return { eid: 0, k: K.kw_continue, v: "", line: n.line, col: n.col }
    }
    if n.k == K.decl {
        let d = n as Decl
        let v = rewrite(g, d.v, loops)
        if d.name in g.saved { return lane_store(ident(n, name_of(g, d.name)), lane(g, n), v) }
        return { ...d, name: name_of(g, d.name), v }
    }
    if n.k == K.assign {
        let a = n as Assign
        let v = rewrite(g, a.v, loops)
        if a.name in g.saved { return lane_store(ident(n, name_of(g, a.name)), lane(g, n), v) }
        return { ...a, name: name_of(g, a.name), v }
    }
    if n.k == K.forrange {
        let f = n as ForRange
        return { ...f, name: name_of(g, f.name), lo: rewrite(g, f.lo, loops), hi: rewrite(g, f.hi, loops),
            body: rewrite(g, f.body, loops + 1) }
    }
    let depth = loops + (n.k in [K.kw_while, K.kw_for] ? 1 : 0)
    node_map_children(n, child => rewrite(g, child, depth))
}

def uses(n: Node, name: str) -> bool {
    if n.k == K.id { return (n as Leaf).v == name }
    if n.k == K.assign && (n as Assign).name == name { return true }
    node_any_child(n, child => uses(child, name))
}

def phase(g: Group, at: Node, body: [Node]) -> Node {
    { eid: 0, k: K.forrange, name: g.lane, lo: num(at, 0), hi: num(at, g.lanes),
        body: block(at, body), line: at.line, col: at.col }
}

def begin_phase(g: Group) -> void {
    g.serial++
    g.lane = name_of(g, "lane" + g.serial as str)
}

def schedule(g: Group, body: Block, depth: long) -> [Node] {
    let out: [Node] = []
    let stmts = body.stmts
    let start = 0
    while start < len(stmts) {
        let stop = start
        while stop < len(stmts) && !has_barrier(g, stmts[stop]) { stop++ }
        let batch: [Node] = []
        begin_phase(g)
        for i in start..stop {
            let n = stmts[i]
            if n.k == K.decl {
                let d = n as Decl
                let op = work_op(g, d.v)
                if op.starts_with("shared_") {
                    if depth != 0 { reject(g, n, "shared storage must be a top-level kernel local"); continue }
                    let size_arg = (d.v as Call).args[0]
                    if size_arg.k != K.num { reject(g, size_arg, "shared storage requires a constant size"); continue }
                    let size = (size_arg as Leaf).v
                    group_scratch(g, n, d.name, (g.binding[d.name]! as TOf).of, (size to long)!)
                    continue
                }
                if uniform(g, d.v) { g.uniform[d.name] = true }
                if stop < len(stmts) && stmts[stop:].some(next => uses(next, d.name)) {
                    g.saved[d.name] = true
                    group_scratch(g, n, d.name, g.binding[d.name]!, g.lanes)
                }
            }
            if n.k != K.void { batch += rewrite(g, n) }
        }
        if len(batch) { out += phase(g, batch[0], batch) }
        if stop == len(stmts) { break }
        let sync = stmts[stop]
        if sync.k == K.forrange {
            let f = sync as ForRange
            if !uniform(g, f.lo) || !uniform(g, f.hi) {
                reject(g, f, "a loop containing a workgroup barrier needs uniform bounds")
                break
            }
            g.uniform[f.name] = true
            g.lane = ""
            let lo = rewrite(g, f.lo)
            let hi = rewrite(g, f.hi)
            let inner = schedule(g, f.body as Block, depth + 1)
            out += { ...f, name: name_of(g, f.name), lo, hi, body: block(f, inner) }
        } else if work_op(g, sync) != "barrier" {
            reject(g, sync, "workgroup barrier must be unconditional or in a uniform range loop")
            break
        }
        start = stop + 1
    }
    out
}

def data(g: Group, at: Node, i: long, elem: Type) -> Node {
    let key = if elem.k == K.tf32 { "floats" } else if elem.k == K.tfloat { "doubles" }
        else if elem.k == K.tbool { "flags" } else if elem.k == K.tlong { "wide" }
        else if elem.k == K.tint && (elem as TInt).w == 4 { (elem as TInt).sg ? "signed" : "unsigned" }
        else { reject(g, at, "GPU kernel parameter has unsupported type"); "signed" }
    let obj = index(ident(at, name_of(g, "inputs")), num(at, i))
    { eid: 0, k: K.dot, obj, key, nline: at.line, ncol: at.col, line: at.line, col: at.col }
}

def dispatch(g: Group, f: Func) -> [Node] {
    g.work = f.params[0]
    g.sync = has_barrier(g, f.body)
    collect(g, f.body)
    let initial: [Node] = []
    begin_phase(g)
    for i in 1..len(f.params) {
        let name = f.params[i]
        let t = f.ptypes[i]
        g.locals[name] = true
        let v: Node = f.body
        if t.k == K.tarr {
            if name in g.written { reject(g, f, "kernel buffer parameters cannot be rebound") }
            v = data(g, f, i - 1, (t as TOf).of)
        } else {
            g.uniform[name] = true
            // Unsized scalar long is passed as an i32 push constant.
            let elem = t
            if t.k == K.tlong { elem = { k: K.tint, w: 4, sg: true, be: false } }
            v = index(data(g, f, i - 1, elem), num(f, 0))
            if t.k == K.tlong { v = { eid: 0, k: K.cast, e: v, typ: t, line: f.line, col: f.col } }
            if name in g.written {
                // Shader push constants initialize a private variable per
                // invocation. A group-wide mutable scalar would let lane
                // k+1 inherit lane k's last value, even without a barrier.
                g.saved[name] = true
                group_scratch(g, f, name, t, g.lanes)
                initial += lane_store(ident(f, name_of(g, name)), lane(g, f), v)
                continue
            }
        }
        g.decls += local(f, name_of(g, name), t, v)
    }
    if len(initial) { g.decls += phase(g, f, initial) }
    schedule(g, f.body as Block, 0)
}

// The generated map, flags and pairwise reduction wrappers follow the same
// input/output order and odd-tail rule as the shader generators.
def pipeline(g: Group, f: Func) -> [Node] {
    let elem = f.ptypes[0]
    let flags = g.site.mode == "gpu_filter_kernel"
    let pairs = g.site.mode == "gpu_reduce_kernel"
    let result: Type = flags ? { k: K.tint, w: 4, sg: true, be: false } : elem
    let src = data(g, f, 0, elem)
    let dst = data(g, f, 1, result)
    begin_phase(g)
    let i = coord(g, f, "global_x")
    let item = index(src, i)
    let value = call(g.site.arg, [item])
    if flags {
        value = {eid: 0, k: K.kw_if, cond: value, then: num(f, 1), els: num(f, 0), has_else: true, line: f.line, col: f.col}
    }
    if pairs {
        let a = binary(i, "*", num(f, 2))
        let b = binary(a, "+", num(f, 1))
        let both = call(g.site.arg, [index(src, a), index(src, b)])
        value = {eid: 0, k: K.kw_if, cond: binary(b, "<", call(ident(f, "len"), [src])),
            then: both, els: index(src, a), has_else: true, line: f.line, col: f.col}
    }
    let guard: Node = {eid: 0, k: K.kw_if, cond: binary(i, "<", call(ident(f, "len"), [dst])),
        then: block(f, [lane_store(dst, i, value)]), els: block(f, []), has_else: false, line: f.line, col: f.col}
    return [phase(g, f, [guard])]
}

def lower(site: KernelSite, f: Func, binding: {str => Type}) -> Node {
    let g: Group = { site, work: "", lanes: site.size[0] * site.size[1] * site.size[2],
        lane: "", serial: 0, locals: {}, written: {}, uniform: {}, saved: {}, decls: [],
        problem: none, sync: false, binding, bytes: 0 }
    let stmts = site.mode == "gpu_kernel" ? dispatch(g, f) : pipeline(g, f)
    if let some(problem) = g.problem { return problem }
    let params = ["x", "y", "z", "inputs"].map(key => name_of(g, key))
    let fn: Func = { eid: 0, k: K.func, params, ptypes: group_type().args, ret: { k: K.tvoid },
        defs: [], ppos: [], arrow: false, eff: 0, label: "", body: block(f, g.decls + stmts), line: f.line, col: f.col }
    { eid: 0, k: K.decl, kind: "def", name: site.name, typ: { k: K.tnone }, v: fn,
        nline: 0, ncol: 0, line: f.line, col: f.col }
}
