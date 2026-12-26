// Specialize the JSON boundary while the caller's record aliases are in scope.
// The generated expression is ordinary Y: checking, lifetimes, the editor and
// every backend see the same typed operations. Only field identifiers and
// compiler-rendered types enter the template; the operand stays an AST node.
import tags from "./tags.y";
import lexer from "./lexer.y";
import parser from "./parser.y";
import types from "./types.y";
import litt from "./literal_type.y";
import node_schema from "./ast_nodes.y";
import type_schema from "./type_nodes.y";

type Codec = {
    code: [str], seq: long,
    // Tokens the text names as jcL0, jcL1, ...: strings and other literals.
    lits: [{ t: long, v: str }],
    // The recursive types, each a branch of the function jcR.
    again: [TRef],
    // Whether the text goes into jcR.
    inside: bool
};

// Types the text names as jcT0, jcT1, ...: they were resolved already, and
// some have no name to write. rename.y reads them back with codec_type.
let codec_types: [Type] = [];
def codec_type(name: str) -> Type { codec_types[unwrap(name[2:] to long)] }
def codec_reset() -> void { codec_types = [] }

def type_text(t: Type) -> str {
    for i in 0..len(codec_types) { if (codec_types[i] == t) { return "jcT" + i as str; }; };
    codec_types += t;
    "jcT" + (len(codec_types) - 1) as str
};

def lit_text(c: Codec, t: long, v: str) -> str {
    c.lits += { t, v };
    "jcL" + (len(c.lits) - 1) as str
};

def codec_name(c: Codec) -> str {
    c.seq++;
    "jc" + c.seq as str
};

// `seen` holds the recursive types around t.
def codec_supported(t: Type, seen: [str]) -> bool {
    if (t.k == K.tref) {
        let r = t as TRef;
        if (r.tmp in seen) { return true; };
        return r.to.k != K.tunk && self(r.to, seen + r.tmp);
    };
    if (len(seen) > 64) { return false; };
    if (t.k == K.trec) {
        let r = t as TRec;
        foreach (f in r.fields) {
            if (f.name.starts_with("$") || !self(f.typ, seen)) { return false; };
        };
        return true;
    };
    if (t.k == K.tarr || t.k == K.topt) {
        let a = t as TOf;
        return self(a.of, seen);
    };
    if (t.k == K.tmap) {
        let m = t as TMap;
        return (m.key.k == K.tstr || plain_enum(m.key)) && self(m.of, seen);
    };
    if (types.enum_name(t) != "") { return types.union_parts(t).all((m) => codec_supported(types.unfold(m), seen)); };
    t.k in [K.tbool, K.tlong, K.tf32, K.tfloat, K.tbyte, K.tstr]
};

// An enum none of whose cases has fields.
def plain_enum(t: Type) -> bool {
    let u = types.unfold(t);
    types.enum_name(u) != "" && types.union_parts(u).all((m) => len(case_parts(m)) == 0)
};
def case_parts(t: Type) -> [Field] { let r = types.unfold(t) as TRec; r.fields };

// The branch of jcR for a recursive type.
def codec_again(c: Codec, r: TRef) -> long {
    for i in 0..len(c.again) { if (c.again[i].tmp == r.tmp) { return i; }; };
    c.again += r;
    len(c.again) - 1
};

def codec_encode(c: Codec, t: Type, x: str) -> str {
    if (t.k == K.tstr) { return "json.str(" + x + ")"; };
    if (t.k == K.tbool) { return "json.boolean(" + x + ")"; };
    if (t.k == K.tfloat || t.k == K.tf32) { return "json.real(" + x + ")"; };
    if (t.k == K.tlong || t.k == K.tbyte) { return "json.num(" + x + ")"; };
    if (t.k == K.tref) {
        let i = codec_again(c, t as TRef) as str;
        return "jcR(" + i + ", jcp" + i + ": " + x + ")";
    };
    if (plain_enum(t)) { return "json.str((" + x + ").name())"; };
    let v = codec_name(c);
    if (t.k == K.topt) {
        let a = t as TOf;
        c.code += "let " + v + " = json.nul(); if let some(" + v + "x) = " + x + " {";
        let value = self(c, a.of, v + "x");
        c.code += v + " = " + value + "; };";
        return v;
    };
    if (t.k == K.tarr) {
        let a = t as TOf;
        c.code += "let " + v + " = json.arr(); foreach (" + v + "x in " + x + ") {";
        let value = self(c, a.of, v + "x");
        c.code += v + " += " + value + "; };";
        return "json.array(" + v + ")";
    };
    if (t.k == K.tunion) {
        // A case without fields is its name, another { "Name": { fields } }.
        c.code += "let " + v + "x = " + x + "; let " + v + " = json.nul();";
        let bare = false;
        foreach (m in types.union_parts(t)) {
            let of = types.unfold(m);
            if (len(case_parts(of)) == 0) { bare = true; continue; };
            let ty = type_text(m);
            c.code += "if (" + v + "x is " + ty + ") { let " + v + "c = " + v + "x as " + ty + "; let " + v + "o = json.obj();";
            let value = self(c, of, v + "c");
            c.code += v + "o[\"" + types.case_name(of) + "\"] = " + value + "; " + v + " = json.object(" + v + "o); } else";
        };
        c.code += bare ? "{ " + v + " = json.str(" + v + "x.name()); };" : "{ };";
        return v;
    };
    c.code += "let " + v + " = json.obj();";
    if (t.k == K.tmap) {
        let m = t as TMap;
        c.code += "foreach (" + v + "k in keys(" + x + ")) { let " + v + "x = " + x + "[" + v + "k]!;";
        let value = self(c, m.of, v + "x");
        c.code += v + "[" + v + (m.key.k == K.tstr ? "k" : "k.name()") + "] = " + value + "; };";
    } else {
        let r = t as TRec;
        foreach (f in r.fields) {
            let value = self(c, f.typ, x + "." + f.name);
            c.code += v + "[\"" + f.name + "\"] = " + value + ";";
        };
    };
    "json.object(" + v + ")"
};

// Give up with the DecodeError in `why`.
def codec_fail(c: Codec) -> str { c.inside ? "return { error: why };" : "let failed = { error: why }; return failed;" };

// Paths are expressions, evaluated only on the error branch.
def codec_guard(c: Codec, condition: str, path: str, expected: str) -> void {
    c.code += "if (" + condition + ") { let why: json.DecodeError = { path: " + path + ", expected: " + lit_text(c, K.str, expected) + " }; " + codec_fail(c) + " };";
};

// What a case may be written as: `"Red", "Green" or {"Id": ...}`.
def enum_forms(t: Type) -> str {
    let forms: [str] = [];
    foreach (m in types.union_parts(t)) {
        let name = "\"" + types.case_name(types.unfold(m)) + "\"";
        forms += types.case_needs(m) == "" ? name : "{" + name + ": ...}";
    };
    if (len(forms) > 12) { forms = forms[:11] + (len(forms) - 11) as str + " more"; };
    if (len(forms) < 2) { return join(forms, ""); };
    join(forms[:len(forms) - 1], ", ") + " or " + forms[len(forms) - 1]
};

// Set `v`, an option of the enum t, from the name in `name`.
def enum_from_name(c: Codec, t: Type, name: str, v: str) -> void {
    let first = true;
    foreach (m in types.union_parts(t)) {
        if (types.case_needs(m) != "") { continue; };
        c.code += (first ? "" : "else ") + "if (" + name + " == \"" + types.case_name(types.unfold(m)) + "\") { "
            + v + " = some(({} as " + type_text(m) + ") as " + type_text(t) + "); }";
        first = false;
    };
    c.code += ";";
};

// A default as source text.
def default_text(c: Codec, n: Node, t: Type) -> str {
    if (n.k == K.dot) {
        let d = n as Dot;
        return "(({} as " + type_text(types.enum_case(t, d.key)) + ") as " + type_text(t) + ")";
    };
    if (n.k == K.un) { return "(-" + self(c, (n as Un).e, t) + ")"; };
    let leaf = n as Leaf;
    if (n.k == K.char) { return "(" + leaf.v + " as byte)"; };
    if (n.k == K.num || n.k == K.bool) { leaf.v } else { lit_text(c, n.k, leaf.v) }
};

// The fields of a record or a case, read from the object `o`.
def codec_fields(c: Codec, all: [Field], o: str, path: str) -> str {
    let fields: [str] = [];
    foreach (f in all) {
        let key = codec_name(c);
        let here = path + " + \"." + f.name + "\"";
        c.code += "let " + key + " = " + o + "[\"" + f.name + "\"];";
        if (f.init != none && !f.opt) {
            let plain = litt.lit_decode(f.init!);
            c.code += "let " + key + "v: " + type_text(f.typ) + " = " + default_text(c, plain, f.typ) + "; if (" + key + " != none) {";
            let value = codec_decode(c, f.typ, key + "!", here);
            c.code += key + "v = " + value + "; };";
            fields += f.name + ": " + key + "v";
            continue;
        };
        if (f.opt) {
            c.code += "if (" + key + " == none) { " + key + " = some(json.nul()); };";
        } else {
            codec_guard(c, key + " == none", here, types.tstr(f.typ));
        };
        fields += f.name + ": " + codec_decode(c, f.typ, key + "!", here);
    };
    "{ " + join(fields, ", ") + " }"
};

def codec_decode(c: Codec, t: Type, x: str, path: str) -> str {
    let v = codec_name(c);
    let ty = type_text(t);
    if (t.k == K.tref) {
        let i = codec_again(c, t as TRef) as str;
        c.code += "let " + v + " = jcR(" + i + ", " + x + "); if let some(" + v + "e) = " + v + ".error { let why: json.DecodeError = { path: " + path + " + "
            + v + "e.path[1:], expected: " + v + "e.expected }; " + codec_fail(c) + " };";
        return v + ".jcp" + i + "!";
    };
    if (t.k == K.topt) {
        let a = t as TOf;
        c.code += "let " + v + ": " + ty + " = none; if (!json.is_null(" + x + ")) {";
        let value = self(c, a.of, x, path);
        c.code += v + " = some(" + value + "); };";
        return v;
    };
    if (t.k == K.tunion) {
        c.code += "let " + v + "x = " + x + "; let " + v + ": " + ty + "? = none;";
        c.code += "if let some(" + v + "s) = json.as_str(" + v + "x) {";
        enum_from_name(c, t, v + "s", v);
        c.code += "};";
        if (!plain_enum(t)) {
            c.code += "if let some(" + v + "o) = json.as_obj(" + v + "x) { if (len(" + v + "o) == 1) {";
            foreach (m in types.union_parts(t)) {
                let all = case_parts(m);
                if (len(all) == 0) { continue; };
                let name = types.case_name(types.unfold(m));
                let here = path + " + \"." + name + "\"";
                let part = codec_name(c);
                c.code += "if let some(" + part + "v) = " + v + "o[\"" + name + "\"] { let " + part + "o = json.as_obj(" + part + "v);";
                codec_guard(c, part + "o == none", here, types.tstr(types.fresh_shape(types.unfold(m))));
                c.code += "let " + part + " = " + part + "o!;";
                let made = codec_fields(c, all, part, here);
                c.code += v + " = some((" + made + " as " + type_text(m) + ") as " + ty + "); };";
            };
            c.code += "}; };";
        };
        codec_guard(c, v + " == none", path, enum_forms(t));
        return v + "!";
    };
    let shown = types.tstr(t);
    let method = shown;
    if (t.k == K.tbyte) { method = "long"; };
    if (t.k == K.tf32) { method = "float"; };
    if (t.k == K.trec || t.k == K.tmap) { method = "obj"; };
    if (t.k == K.tarr) { method = "arr"; };
    c.code += "let " + v + "o = json.as_" + method + "(" + x + ");";
    codec_guard(c, v + "o == none", path, shown);
    c.code += "let " + v + "x = " + v + "o!;";
    if (t.k == K.trec) {
        let r = t as TRec;
        let made = codec_fields(c, r.fields, v + "x", path);
        c.code += "let " + v + ": " + ty + " = " + made + ";";
    } else if (t.k == K.tarr) {
        let a = t as TOf;
        c.code += "let " + v + ": " + ty + " = []; for " + v + "i in 0..len(" + v + "x) {";
        let value = self(c, a.of, v + "x[" + v + "i]", path + " + \"[\" + " + v + "i as str + \"]\"");
        c.code += v + " += " + value + "; };";
    } else if (t.k == K.tmap) {
        let m = t as TMap;
        c.code += "let " + v + ": " + ty + " = {}; foreach (" + v + "k in keys(" + v + "x)) {";
        let here = path + " + \".\" + " + v + "k";
        let key = v + "k";
        if (m.key.k != K.tstr) {
            key = v + "c!";
            c.code += "let " + v + "c: " + type_text(m.key) + "? = none;";
            enum_from_name(c, types.unfold(m.key), v + "k", v + "c");
            codec_guard(c, v + "c == none", here, "a key " + enum_forms(types.unfold(m.key)));
        };
        let value = self(c, m.of, v + "x[" + v + "k]!", here);
        c.code += v + "[" + key + "] = " + value + "; };";
    } else if (t.k == K.tf32) {
        c.code += "let " + v + " = " + v + "x as f32;";
        // Match json.as_float: reject overflow and nonzero underflow.
        codec_guard(c, v + "x != 0.0 && " + v + " * 0.5f == " + v, path, shown);
    } else if (t.k == K.tbyte) {
        codec_guard(c, v + "x < 0 || " + v + "x > 255", path, shown);
        c.code += "let " + v + " = " + v + "x as byte;";
    } else { return v + "x"; };
    v
};

// def jcR(which, one value of each recursive type) for encoding, and for
// decoding def jcR(which, value) -> { one of each, error }.
def codec_recursion(c: Codec, decode: bool) -> str {
    if (len(c.again) == 0) { return ""; };
    let main = c.code;
    c.code = [];
    c.inside = true;
    let i = 0;
    while (i < len(c.again)) {
        let r = c.again[i];
        let p = "jcp" + i as str;
        c.code += "if (jcw == " + i as str + ") {";
        if (decode) {
            let value = codec_decode(c, r.to, "jcv", "\"$\"");
            c.code += "return { " + p + ": " + value + " }; };";
        } else {
            c.code += "let " + p + "v = " + p + "!;";
            let value = codec_encode(c, r.to, p + "v");
            c.code += "return " + value + "; };";
        };
        i++;
    };
    let params: [str] = [];
    let outs: [str] = [];
    for j in 0..len(c.again) {
        let ty = type_text(c.again[j]);
        params += "jcp" + j as str + "?: " + ty;
        outs += "jcp" + j as str + "?: " + ty;
    };
    let body = join(c.code, " ");
    c.code = main;
    if (decode) { "def jcR(jcw: long, jcv: json.Val) -> { " + join(outs, ", ") + ", error?: json.DecodeError } { " + body + " return {}; };" }
    else { "def jcR(jcw: long, " + join(params, ", ") + ") -> json.Val { " + body + " json.nul() };" }
};

def codec_call(t: Type, arg: Node, decode: bool, ln: long, col: long) -> Node {
    if (!codec_supported(t, [])) {
        return { eid: 0, k: K.err, msg: "unsupported JSON conversion type: " + types.tstr(t), line: ln, col: col };
    };
    let c: Codec = { code: [], seq: 0, lits: [], again: [], inside: false };
    let ty = type_text(t);
    let text = "";
    if (decode) {
        let value = codec_decode(c, t, "input", "\"$\"");
        text = "def (input: json.Val) -> { value: " + ty + " } | { error: json.DecodeError } {" + codec_recursion(c, true)
            + join(c.code, " ") + "let decoded = { value: " + value + " }; decoded }";
    } else {
        let value = codec_encode(c, t, "input");
        text = "def (input: " + ty + ") -> json.Val {" + codec_recursion(c, false) + join(c.code, " ") + " " + value + " }";
    };
    let tokens = lexer.tokenize(text);
    for i in 0..len(tokens) {
        let token = tokens[i];
        token.line = ln;
        token.col = col;
        if (token.t != K.id) { continue; };
        // These references are generated by the codec, not names looked
        // up in the caller. A module alias must not hide or redirect them.
        if (token.v == "json" && tokens[i + 1].v == ".") { token.v = "#json"; }
        else if (token.v.starts_with("jcT")) { token.v = "#t" + token.v[3:]; }
        else if (token.v.starts_with("jcL")) {
            let lit = c.lits[unwrap(token.v[3:] to long)];
            token.t = lit.t;
            token.v = lit.v;
        };
    };
    let fn = parser.parse_expr(tokens, 0);
    { eid: 0, k: K.call, callee: fn.node, args: [arg], names: [], order: [], line: ln, col: col }
};

export { codec_call, codec_type, codec_reset };
