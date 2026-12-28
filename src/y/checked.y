// A checked tree and its facts have the same lifetime. Zero denotes an
// unnumbered expression. Source positions are only for diagnostics.
import tags from "./tags.y";
import parser from "./parser.y";

type PromiseCheck = { name: str, eff: long, line: long, col: long };

type CheckedUnit = {
    max_eid: long, expr_type: [Type], expr_alloc: [bool], expr_ctx: [long],
    inferred_ret: [Type], fn_types: {str => Type}, method_target: [str],
    scalar_arrays: {str => bool}, local_options: {long => bool}, inline_results: {long => bool}, catch_types: {long => Type}, group_scratch: {long => bool},
    json_shape: [long], saw_region: bool, saw_view_cases: bool, promises: [PromiseCheck]
};

def checked_ensure(cu: CheckedUnit, eid: long) -> void {
    let unknown = cu.expr_type[0];
    let missing = cu.inferred_ret[0];
    while len(cu.expr_type) <= eid {
        cu.expr_type += unknown
        cu.expr_alloc += false
        cu.expr_ctx += 0
        cu.inferred_ret += missing
        cu.method_target += ""
        cu.json_shape += -1
    }
    if eid > cu.max_eid { cu.max_eid = eid }
}

def checked_new(max_eid: long) -> CheckedUnit {
    let cu: CheckedUnit = { max_eid, expr_type: [{ k: K.tunk }], expr_alloc: [false], expr_ctx: [0],
        inferred_ret: [{ k: K.tnone }], fn_types: {}, method_target: [""], scalar_arrays: {}, local_options: {}, inline_results: {}, catch_types: {}, group_scratch: {}, json_shape: [-1], saw_region: false, saw_view_cases: false, promises: [] };
    checked_ensure(cu, max_eid);
    cu
}

def checked_add_promise(cu: CheckedUnit, name: str, eff: long, line: long, col: long) -> void {
    cu.promises += { name: name, eff: eff, line: line, col: col };
};
def checked_promises(cu: CheckedUnit) -> [PromiseCheck] { cu.promises };

def fresh_eid(cu: CheckedUnit) -> long {
    checked_ensure(cu, cu.max_eid + 1);
    cu.max_eid
}

def checked_set_type(cu: CheckedUnit, n: Node, t: Type) -> void {
    if n.eid > 0 { cu.expr_type[n.eid] = t }
}
def checked_type(cu: CheckedUnit, n: Node) -> Type { cu.expr_type[n.eid] }
def checked_set_alloc(cu: CheckedUnit, n: Node, context: long) -> void {
    if n.eid > 0 {
        cu.expr_alloc[n.eid] = true
        cu.expr_ctx[n.eid] |= context
    }
}
def checked_alloc(cu: CheckedUnit, n: Node) -> bool { cu.expr_alloc[n.eid] }
def checked_ctx(cu: CheckedUnit, n: Node) -> long { cu.expr_ctx[n.eid] }
def checked_set_ret(cu: CheckedUnit, f: Func, t: Type) -> void {
    if f.eid > 0 { cu.inferred_ret[f.eid] = t }
}
def checked_ret(cu: CheckedUnit, f: Func) -> Type { cu.inferred_ret[f.eid] }
def assign_eids(ast: Block) -> { ast: Block, max_eid: long } {
    let ids = { next: 0 };
    let tree = number_node(ids, ast);
    { ast: tree as Block, max_eid: ids.next }
}
