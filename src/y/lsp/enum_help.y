// What an enum offers in completion and hover: its cases after its name and in
// a pattern, and what a value of it can do. All of it comes from the types of the
// last check.
import tags from "../tags.y";
import type_schema from "../type_nodes.y";
import types from "../types.y";
import rename from "../rename.y";
import scan from "./scan.y";

type EnumMember = { name: str, detail: str, doc: str, method: bool };

// The enum `name` stands for, under its own name or another one, or tnone.
def enum_type(name: str) -> Type {
    for alias in rename.rn_types_out_get() {
        if alias.name == name && types.enum_name(types.unfold(alias.typ)) != "" { return types.unfold(alias.typ) }
    }
    types.enum_named(name)
}

def case_detail(case: Type, owner: str) -> str {
    let shape = types.unfold(case);
    if len((shape as TRec).fields) == 0 { return owner }
    types.tstr(types.fresh_shape(shape))
}

def enum_cases(t: Type) -> [EnumMember] {
    let u = types.unfold(t);
    let owner = types.enum_name(u);
    if owner == "" { return [] }
    types.union_parts(u).map(m => ({ name: types.case_name(types.unfold(m)), detail: case_detail(m, owner), doc: "A case of " + owner + ".", method: false } as EnumMember))
}

// After `Color.`: the cases, and what the compiler makes from them.
def enum_statics(t: Type) -> [EnumMember] {
    let out = enum_cases(t);
    let owner = types.enum_name(types.unfold(t));
    if owner == "" { return out }
    out += { name: "names", detail: "[str]", doc: "The names of the cases, in order.", method: false };
    if types.union_parts(types.unfold(t)).all(m => types.case_needs(m) == "") {
        out += { name: "cases", detail: "[" + owner + "]", doc: "Every case, in order.", method: false }
    }
    out
}

// After a value: the fields every case has, and its name.
def enum_values(t: Type) -> [EnumMember] {
    let out: [EnumMember] = [];
    let u = types.unfold(t);
    if !types.of_enum(u) { return out }
    if u.k == K.tunion {
        let ms = types.union_parts(u);
        for f in (types.unfold(ms[0]) as TRec).fields {
            if ms.all(m => (types.unfold(m) as TRec).fields.some(g => g.name == f.name && types.teq(f.typ, g.typ))) { out += { name: f.name, detail: types.tstr(f.typ), doc: "", method: false } }
        }
    }
    out += { name: "name", detail: "name() -> str", doc: "The name of the case.", method: true };
    out
}

// Where the value a pattern is matched against ends, when a pattern can start at
// `off`: after `x is`, or in an arm of `match x { ... }`. Otherwise -1.
def pattern_subject(text: str, spans: [Span], off: long) -> long {
    let i = len(spans) - 1;
    while i >= 0 && spans[i].end > off { i-- }
    let word = (n: long) => n < 0 ? "" : text[spans[n].off:spans[n].end];
    if word(i) == "is" { return i > 0 ? spans[i - 1].end + 1 : -1 }
    if !(word(i) in ["{", ",", "|", "("]) { return -1 }
    let depth = 0;
    while i >= 0 {
        let w = word(i);
        if w in [")", "]", "}"] { depth++ }
        else if w in ["(", "[", "{"] {
            if depth > 0 { depth-- }
            else if w == "(" && word(i - 1) == "some" {}
            else if w == "{" { break }
            else { return -1 }
        }
        i--
    }
    let open = i;
    while i > 0 && open - i < 40 {
        i--;
        let w = word(i);
        if w == "match" { return i + 1 < open ? spans[open - 1].end + 1 : -1 }
        if w in [";", "{", "}", "=>"] { return -1 }
    }
    return -1
}

// The enum in a value of type t, or in what an option holds.
def enum_of(t: Type) -> Type {
    let u = types.unfold(t);
    u.k == K.topt ? types.unfold((u as TOf).of) : u
}

export { EnumMember, enum_type, enum_cases, enum_statics, enum_values, enum_of, pattern_subject };
