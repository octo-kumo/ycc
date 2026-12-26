// literal_type.y — the type a literal argument gives a missing parameter type.
//
// The parser uses this for a default value's inferred annotation
// (`def f(a = 1)`), and infer_params.y uses the same function on call-site
// arguments and binary operands. One definition keeps the two passes from
// disagreeing about what `1`, `1.0`, `"x"` or `true` implies.

import tags from "./tags.y";
import node_schema from "./ast_nodes.y";
import type_schema from "./type_nodes.y";
import lexer from "./lexer.y";

def lit_type(node: Node) -> Type {
    let k: long = node.k;
    if (k == K.num) {
        let leaf = node as Leaf;
        num_lit_type(leaf.v)
    }
    else if (k == K.bignum) { let ty: Type = { k: K.tbigint }; ty }
    else if (k == K.str) { let ty: Type = { k: K.tstr }; ty }
    else if (k == K.bool) { let ty: Type = { k: K.tbool }; ty }
    else if (k == K.char) { let ty: Type = { k: K.tbyte }; ty }
    else if (k == K.un) {
        let un = node as Un;
        lit_type_neg(un)
    }
    else { let ty: Type = { k: K.tnone }; ty }
};

def lit_type_neg(node: Un) -> Type {
    let e = node.e;
    if (node.op == "-" && e.k == K.num) {
        let leaf = e as Leaf;
        num_lit_type(leaf.v)
    } else { let ty: Type = { k: K.tnone }; ty }
};

def u64_type() -> Type { let ty: Type = { k: K.tint, w: 8, sg: false, be: false }; ty };

// float when the literal has a fraction or an exponent (radix literals
// like 0xE1 never do), u64 for a decimal only that holds.
def num_lit_type(s: str) -> Type {
    if (lexer.radix_of(s) == 0 && len(s) > 1 && s[len(s) - 1] == 'f') { return { k: K.tf32 }; };
    if (len(s) > 18 && lexer.radix_of(s) == 0 && !s.contains(".") && !s.contains("e") && !s.contains("E")
        && lexer.int_lit_class(s) == 1) { return u64_type(); };
    if (lexer.radix_of(s) != 0) { { k: K.tlong } }
    else if (index_of(s, ".") >= 0 || index_of(s, "e") >= 0 || index_of(s, "E") >= 0) { { k: K.tfloat } }
    else { { k: K.tlong } }
};

// The enum a default like `Color.Red` or `shapes.Color.Red` names, as written.
def case_owner(node: Node) -> Type {
    if node.k == K.dot {
        let of = (node as Dot).obj;
        if of.k == K.id { return { k: K.tname, name: (of as Leaf).v } }
        if of.k == K.dot && (of as Dot).obj.k == K.id { return { k: K.tname, name: ((of as Dot).obj as Leaf).v + "." + (of as Dot).key } }
    }
    { k: K.tnone }
}

// A default as text, for a package's interface: `v` none, `o` optional, else a
// letter for the kind and the literal's text. An enum case is `e` and its name;
// the declared type says which enum it is of.
const LIT_KINDS: {str => long} = { "n": K.num, "s": K.str, "b": K.bool, "c": K.char, "i": K.bignum };
def lit_code(d: Node) -> str {
    if d.k == K.void { return "v" }
    if d.k == K.optarg { return "o" }
    if d.k == K.un { return "-" + lit_code((d as Un).e) }
    if d.k == K.dot { return "e" + (d as Dot).key }
    for t in LIT_KINDS { if LIT_KINDS[t]! == d.k { return t + (d as Leaf).v } }
    "v"
}
def lit_decode(c: str) -> Node {
    let t = c[:1];
    if t == "v" { return { eid: 0, k: K.void, line: 0, col: 0 } }
    if t == "o" { return { eid: 0, k: K.optarg, line: 0, col: 0 } }
    if t == "e" { return { eid: 0, k: K.dot, obj: { eid: 0, k: K.void, line: 0, col: 0 }, key: c[1:], line: 0, col: 0, nline: 0, ncol: 0 } }
    if t == "-" { return { eid: 0, k: K.un, op: "-", e: self(c[1:]), line: 0, col: 0 } }
    { eid: 0, k: LIT_KINDS[t]!, v: c[1:], line: 0, col: 0 }
}

export { case_owner, lit_type, lit_type_neg, num_lit_type, u64_type, lit_code, lit_decode };
