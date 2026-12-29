import frontend from "./frontend.y";
import types from "../../src/y/types.y";
import facts from "../../src/y/checked.y";
import litt from "../../src/y/literal_type.y";

// A renamed identifier has one owner. Locals used by a different function
// live in lexical cells; unshared locals and globals can be plain C variables.
type CgBindings = {
    owners: { str => long }, uses: [(str, long)], next: long,
    declared: { str => Type }, globals: { str }, captured: { str }, variables: { str => str }
}

def cg_visit(b: CgBindings, node: Node, owner: long) -> void {
    node_walk(node, n => {
        if n is Func {
            let id = ++ b.next
            for i in 0..len(n.params) {
                b.owners[n.params[i]] = id
                b.declared[n.params[i]] = n.ptypes[i]
            }
            node_each_child(n, child => cg_visit(b, child, id))
            return false
        }
        if n is Decl | ForRange | Foreach { b.owners[n.name] = owner }
        if n is Decl { b.declared[n.name] = n.typ }
        if n is Leaf && n.k == K.id { b.uses += (n.v, owner) }
        if n is Assign { b.uses += (n.name, owner) }
        true
    })
}

type Cg = {
    tree: CgTree, unit: CheckedUnit, declared: { str => Type }, variables: { str => str },
    globals: { str }, captured: { str }, serial: long, functions: [str], shapes: { str => str }
}

def cg_begin(tree: CgTree) -> Cg {
    let b: CgBindings = { owners: {}, uses: [], next: 0, declared: {}, globals: set{}, captured: set{}, variables: {} }
    for n in tree.root.stmts { if n is Decl { b.globals.add(n.name) } }
    cg_visit(b, tree.root, 0)
    for use in b.uses {
        let (name, owner) = use
        if !(name in b.globals) && (b.owners[name] ?? owner) != owner { b.captured.add(name) }
    }
    let i = 0
    for name in b.owners {
        if !(name in b.captured) { b.variables[name] = f"cg_var_{i}" }
        i++
    }
    { tree, unit: tree.unit, declared: b.declared, variables: b.variables, globals: b.globals,
        captured: b.captured, serial: 0, functions: [], shapes: {} }
}

def cg_locals(g: Cg, node: Node) -> str {
    let out = ""
    node_walk(node, n => {
        if n is Func { return false }
        if n is Decl | ForRange | Foreach {
            if !(n.name in g.globals) {
                if let some(local) = g.variables[n.name] { out += "Yv *" + local + "=NULL;" }
            }
        }
        true
    })
    out
}

// The checker can leave synthetic nodes (notably inserted defaults) without
// an expression type. Recover only what the boxed operations need.
def cg_type(g: Cg, n: Node) -> Type {
    if n.k == K.cast { return types.unfold((n as Narrow).typ) }
    if n.k == K.convert { return { k: K.topt, of: types.unfold((n as Narrow).typ) } }
    let t = types.unfold(facts.checked_type(g.unit, n))
    if t.k != K.tunk && t.k != K.tnone { return t }
    if n.k == K.id { return types.unfold(g.declared[(n as Leaf).v] ?? types.t_unk()) }
    if n is Block && len(n.stmts) { return self(g, n.stmts[len(n.stmts) - 1]) }
    if n is If && n.has_else { return self(g, n.then) }
    if n.k == K.bstr { return { k: K.tarr, of: { k: K.tbyte } } }
    if n is ArrLit { return { k: K.tarr, of: len(n.elems) ? self(g, n.elems[0]) : types.t_unk() } }
    if n is Slice { return self(g, n.arr) }
    if n is Index { return types.arr_elem_of(self(g, n.arr)) }
    if n.k == K.num { return litt.num_lit_type((n as Leaf).v) }
    if n.k == K.str { return { k: K.tstr } }
    if n.k == K.rec { return { k: K.trec, fields: [] } }
    if n is Func { return { k: K.tfunc, args: n.ptypes, ret: n.ret, eff: n.eff } }
    types.t_unk()
}
