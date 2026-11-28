// Infer omitted parameter types after value names have been resolved.
// Literal defaults are handled by the parser, and arrow parameters by
// the checker. Body hints take precedence over literal call arguments.

import tags from "./tags.y";
import node_schema from "./ast_nodes.y";
import type_schema from "./type_nodes.y";
import parser from "./parser.y";
import litt from "./literal_type.y";

type InferFunc = { fn: Func, hints: [long] };

const INFER_CONFLICT = -1;

def bin_hint(op: str, other: Node) -> Type {
    let out: Type = { k: K.tnone };
    let ht = litt.lit_type(other);
    if (ht.k != K.tnone) {
        if (op == "+" && ht.k == K.tstr) { out = { k: K.tstr }; }
        else if (index_of("+-*/%", op) >= 0) {
            if (ht.k == K.tlong || ht.k == K.tbyte || ht.k == K.tfloat || ht.k == K.tbigint) {
                if (ht.k == K.tfloat) { out = { k: K.tfloat }; }
                else { out = { k: K.tlong }; };
            };
        }
        else if (op in ["<", ">", "<=", ">="]) { out = ht; }
        else if (op == "==" || op == "!=") { out = ht; }
        else if (op in ["&", "|", "^", "<<", ">>", ">>>"]) { out = { k: K.tlong }; }
        else if ((op == "&&" || op == "||") && ht.k == K.tbool) { out = { k: K.tbool }; };
    };
    out
};

// Combine evidence without depending on traversal order. The numeric
// cases widen the smaller integer, or promote it to float or bigint.
def hint_merge(a: long, b: long) -> long {
    if (a == b || b == K.tnone) { return a; };
    if (a == K.tnone) { return b; };
    if (a == K.tbyte || a == K.tlong) {
        if (b == K.tfloat || b == K.tbigint || b == K.tlong) { return b; };
        if (b == K.tbyte) { return a; };
    };
    if (b == K.tbyte || b == K.tlong) {
        if (a == K.tfloat || a == K.tbigint) { return a; };
    };
    INFER_CONFLICT
};

def hint_operand(operand: Node, other: Node, op: str, fn: Func, hints: [long]) -> void {
    if (operand.k != K.id) { return; };
    let id: Leaf = operand;
    for i in 0..len(fn.params) {
        if (fn.params[i] == id.v && fn.ptypes[i].k == K.tnone) {
            hints[i] = hint_merge(hints[i], bin_hint(op, other).k);
            return;
        };
    };
};

def hint_body(n: Node, fn: Func, hints: [long]) -> void {
    if (n.k == K.func) { return; };
    if (n.k == K.bin) {
        let b: Bin = n;
        hint_operand(b.l, b.r, b.op, fn, hints);
        hint_operand(b.r, b.l, b.op, fn, hints);
    };
    node_each_child(n, (child: Node) => hint_body(child, fn, hints));
};

def infer_apply(fn: Func, hints: [long]) -> void {
    for i in 0..len(hints) {
        if (hints[i] != INFER_CONFLICT && hints[i] != K.tnone && fn.ptypes[i].k == K.tnone) {
            fn.ptypes[i] = { k: hints[i] };
        };
    };
};

def infer_slots(fn: Func) -> [long] {
    let hints: [long] = [];
    for i in 0..len(fn.ptypes) { hints += K.tnone; };
    hints
};

def infer_missing(fn: Func) -> bool {
    !fn.arrow && fn.ptypes.some((t) => t.k == K.tnone)
};

def infer_collect(n: Node, ix: NameIx, defs: [InferFunc]) -> void {
    if (n.k == K.func) {
        let fn: Func = n;
        if (infer_missing(fn)) {
            let hints = infer_slots(fn);
            hint_body(fn.body, fn, hints);
            infer_apply(fn, hints);
        };
    };
    node_each_child(n, (child: Node) => infer_collect(child, ix, defs));
    if (n.k == K.decl) {
        let d: Decl = n;
        if (d.kind == "def" && d.v.k == K.func) {
            let fn: Func = d.v;
            if (infer_missing(fn)) {
                parser.nameix_put(ix, d.name, len(defs));
                defs += { fn: fn, hints: infer_slots(fn) };
            };
        };
    };
};

def infer_calls(n: Node, ix: NameIx, defs: [InferFunc]) -> void {
    if (n.k == K.call) {
        let c: Call = n;
        if (c.callee.k == K.id) {
            let id: Leaf = c.callee;
            let at = parser.nameix_get(ix, id.v);
            if (at >= 0) {
                let d = defs[at];
                let count = if (len(c.args) < len(d.hints)) { len(c.args) } else { len(d.hints) };
                for i in 0..count {
                    if (d.fn.ptypes[i].k == K.tnone) {
                        d.hints[i] = hint_merge(d.hints[i], litt.lit_type(c.args[i]).k);
                    };
                };
            };
        };
    };
    node_each_child(n, (child: Node) => infer_calls(child, ix, defs));
};

def infer_program(ast: Block) -> Block {
    let ix = parser.nameix_new(16);
    let defs: [InferFunc] = [];
    foreach (n in ast.stmts) { infer_collect(n, ix, defs); };
    if (len(defs) > 0) {
        foreach (n in ast.stmts) { infer_calls(n, ix, defs); };
        foreach (d in defs) { infer_apply(d.fn, d.hints); };
    };
    ast
};

export { infer_program };
