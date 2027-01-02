// Infer omitted parameter types after value names have been resolved.
// Literal defaults are handled by the parser, and arrow parameters by
// the checker. Body hints take precedence over literal call arguments.

import tags from "./tags.y";
import facts from "./checked.y";
import node_schema from "./ast_nodes.y";
import type_schema from "./type_nodes.y";
import parser from "./parser.y";
import litt from "./literal_type.y";
import types from "./types.y";

// Keep the complete type: a tag alone loses an integer's width and sign,
// or the payload of a checked conversion.
type InferFunc = { fn: Func, hints: [Type] };

let INFER_CONFLICT: Type = { k: K.tunk };
let INFER_EMPTY: Type = { k: K.tnone };

def hint_type(node: Node) -> Type {
    if (node.k == K.cast || node.k == K.convert) {
        let conv = node as Narrow;
        if (node.k == K.convert) { return { k: K.topt, of: conv.typ }; };
        return conv.typ;
    };
    litt.lit_type(node)
};

def bin_hint(op: str, other: Node) -> Type {
    let out: Type = { k: K.tnone };
    let ht = hint_type(other);
    if (ht.k != K.tnone) {
        if (op == "+" && ht.k == K.tstr) { out = { k: K.tstr }; }
        else if (index_of("+-*/%", op) >= 0) {
            if (types.int_width(ht) != 0 || ht.k == K.tf32 || ht.k == K.tfloat || ht.k == K.tbigint) {
                if (ht.k == K.tf32 || ht.k == K.tfloat || ht.k == K.tint) { out = ht; }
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

// Combine evidence by lossless widening. Mixed signs sometimes need a
// third type: e.g. neither i16 nor u16 covers the other.
def hint_merge(a: Type, b: Type) -> Type {
    if (b.k == K.tnone || a.k == K.tunk) { return a; };
    if (a.k == K.tnone || b.k == K.tunk) { return b; };
    if (types.teq(a, b)) { return a; };
    if (types.int_width(a) != 0 && types.tcompat(a, b)) { return b; };
    if (types.int_width(b) != 0 && types.tcompat(b, a)) { return a; };
    if (types.int_width(a) != 0 && types.int_width(b) != 0) {
        if (types.unsigned_word(a) || types.unsigned_word(b)) { return { k: K.tbigint }; };
        return { k: K.tlong };
    };
    INFER_CONFLICT
};

def hint_operand(operand: Node, other: Node, op: str, fn: Func, hints: [Type]) -> void {
    if (operand.k != K.id) { return; };
    let id = operand as Leaf;
    for i in 0..len(fn.params) {
        if (fn.params[i] == id.v && fn.ptypes[i].k == K.tnone) {
            hints[i] = hint_merge(hints[i], bin_hint(op, other));
            return;
        };
    };
};

def hint_body(n: Node, fn: Func, hints: [Type]) -> void {
    if (n.k == K.func) { return; };
    if (n.k == K.bin) {
        let b = n as Bin;
        hint_operand(b.l, b.r, b.op, fn, hints);
        hint_operand(b.r, b.l, b.op, fn, hints);
    };
    node_each_child(n, (child: Node) => hint_body(child, fn, hints));
};

def infer_apply(fn: Func, hints: [Type]) -> void {
    for i in 0..len(hints) {
        if (hints[i].k != K.tunk && hints[i].k != K.tnone && fn.ptypes[i].k == K.tnone) {
            fn.ptypes[i] = hints[i];
        };
    };
};

def infer_slots(fn: Func) -> [Type] {
    let hints: [Type] = [];
    for i in 0..len(fn.ptypes) { hints += INFER_EMPTY; };
    hints
};

def infer_missing(fn: Func) -> bool {
    !fn.arrow && fn.ptypes.some((t) => t.k == K.tnone)
};

def infer_collect(n: Node) -> void {
    if (n.k == K.func) {
        let fn = n as Func;
        if (infer_missing(fn)) {
            let hints = infer_slots(fn);
            hint_body(fn.body, fn, hints);
            infer_apply(fn, hints);
        };
    };
};

def infer_decl(n: Node, ix: NameIx, defs: [InferFunc]) -> void {
    if (n.k == K.decl) {
        let d = n as Decl;
        if (d.kind == "def" && d.v.k == K.func) {
            let fn = d.v as Func;
            if (infer_missing(fn)) {
                parser.nameix_put(ix, d.name, len(defs));
                defs += { fn: fn, hints: infer_slots(fn) };
            };
        };
    };
};

def infer_calls(n: Node, ix: NameIx, defs: [InferFunc]) -> void {
    if (n.k == K.call) {
        let c = n as Call;
        if (c.callee.k == K.id) {
            let id = c.callee as Leaf;
            let at = parser.nameix_get(ix, id.v);
            if (at >= 0) {
                let d = defs[at];
                let count = if (len(c.args) < len(d.hints)) { len(c.args) } else { len(d.hints) };
                for i in 0..count {
                    if (d.fn.ptypes[i].k == K.tnone) {
                        let old = d.hints[i];
                        let hint = hint_type(c.args[i]);
                        // Mixed literal calls can suggest float. The checker
                        // still requires each integer to fit exactly.
                        if ((old.k == K.tlong && hint.k == K.tfloat) || (old.k == K.tfloat && hint.k == K.tlong)) {
                            d.hints[i] = { k: K.tfloat };
                        } else if ((old.k == K.tlong && hint.k == K.tf32) || (old.k == K.tf32 && hint.k == K.tlong)) {
                            d.hints[i] = { k: K.tf32 };
                        } else if ((old.k == K.tf32 && hint.k == K.tfloat) || (old.k == K.tfloat && hint.k == K.tf32)) {
                            d.hints[i] = { k: K.tfloat };
                        } else {
                            d.hints[i] = hint_merge(old, hint);
                        };
                    };
                };
            };
        };
    };

};

def infer_program(ast: Block, checked?: CheckedUnit) -> Block {
    let ix = parser.nameix_new(16);
    let defs: [InferFunc] = [];
    let collect = (n: Node) => { infer_collect(n); true };
    for stmt in ast.stmts {
        if let some(cu) = checked {
            if stmt.k == K.decl && (stmt as Decl).v.k == K.func && infer_missing((stmt as Decl).v as Func) {
                facts.open_stmt(cu, stmt)
            }
        }
        node_walk(stmt, collect)
    }
    node_walk(ast, (n: Node) => { infer_decl(n, ix, defs); true });
    if (len(defs) > 0) {
        let visit = (n: Node) => { infer_calls(n, ix, defs); true };
        for stmt in ast.stmts {
            if let some(cu) = checked { facts.open_stmt(cu, stmt) }
            node_walk(stmt, visit)
        }
        foreach (d in defs) { infer_apply(d.fn, d.hints); };
    };
    ast
};

export { infer_program };
