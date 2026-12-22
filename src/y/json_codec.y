// Specialize the JSON boundary while the caller's record aliases are in scope.
// The generated expression is ordinary Y: checking, lifetimes, the editor and
// every backend see the same typed operations. Only field identifiers and
// compiler-rendered types enter the template; the operand stays an AST node.
import tags from "./tags.y";
import lexer from "./lexer.y";
import parser from "./parser.y";
import types from "./types.y";

type Codec = { code: [str], seq: long };

def codec_name(c: Codec) -> str {
    c.seq++;
    "jc" + c.seq as str
};

def codec_supported(t: Type, depth: long) -> bool {
    if (depth > 64) { return false; };
    if (t.k == K.trec) {
        let r = t as TRec;
        foreach (f in r.fields) {
            if (f.name.starts_with("$") || !self(f.typ, depth + 1)) { return false; };
        };
        return true;
    };
    if (t.k == K.tarr || t.k == K.topt) {
        let a = t as TOf;
        return self(a.of, depth + 1);
    };
    if (t.k == K.tmap) {
        let m = t as TMap;
        return m.key.k == K.tstr && self(m.of, depth + 1);
    };
    t.k in [K.tbool, K.tlong, K.tfloat, K.tbyte, K.tstr]
};

def codec_encode(c: Codec, t: Type, x: str) -> str {
    if (t.k == K.tstr) { return "json.str(" + x + ")"; };
    if (t.k == K.tbool) { return "json.boolean(" + x + ")"; };
    if (t.k == K.tfloat) { return "json.real(" + x + ")"; };
    if (t.k == K.tlong || t.k == K.tbyte) { return "json.num(" + x + ")"; };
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
    c.code += "let " + v + " = json.obj();";
    if (t.k == K.tmap) {
        let m = t as TMap;
        c.code += "foreach (" + v + "k in keys(" + x + ")) { let " + v + "x = " + x + "[" + v + "k]!;";
        let value = self(c, m.of, v + "x");
        c.code += v + "[" + v + "k] = " + value + "; };";
    } else {
        let r = t as TRec;
        foreach (f in r.fields) {
            let value = self(c, f.typ, x + "." + f.name);
            c.code += v + "[\"" + f.name + "\"] = " + value + ";";
        };
    };
    "json.object(" + v + ")"
};

// Paths are expressions, evaluated only on the error branch.
def codec_guard(c: Codec, condition: str, path: str, expected: str) -> void {
    c.code += "if (" + condition + ") { let why: json.DecodeError = { path: " + path + ", expected: \"" + expected + "\" }; let failed = { error: why }; return failed; };";
};

def codec_decode(c: Codec, t: Type, x: str, path: str) -> str {
    let v = codec_name(c);
    let ty = types.tstr(t);
    if (t.k == K.topt) {
        let a = t as TOf;
        c.code += "let " + v + ": " + ty + " = none; if (!json.is_null(" + x + ")) {";
        let value = self(c, a.of, x, path);
        c.code += v + " = some(" + value + "); };";
        return v;
    };
    let method = ty;
    if (t.k == K.tbyte) { method = "long"; };
    if (t.k == K.trec || t.k == K.tmap) { method = "obj"; };
    if (t.k == K.tarr) { method = "arr"; };
    c.code += "let " + v + "o = json.as_" + method + "(" + x + ");";
    codec_guard(c, v + "o == none", path, ty);
    c.code += "let " + v + "x = " + v + "o!;";
    if (t.k == K.trec) {
        let r = t as TRec;
        let fields: [str] = [];
        foreach (f in r.fields) {
            let key = codec_name(c);
            let here = path + " + \"." + f.name + "\"";
            c.code += "let " + key + " = " + v + "x[\"" + f.name + "\"];";
            if (f.opt) {
                c.code += "if (" + key + " == none) { " + key + " = some(json.nul()); };";
            } else {
                codec_guard(c, key + " == none", here, types.tstr(f.typ));
            };
            let value = self(c, f.typ, key + "!", here);
            fields += f.name + ": " + value;
        };
        c.code += "let " + v + ": " + ty + " = { " + join(fields, ", ") + " };";
    } else if (t.k == K.tarr) {
        let a = t as TOf;
        c.code += "let " + v + ": " + ty + " = []; for " + v + "i in 0..len(" + v + "x) {";
        let value = self(c, a.of, v + "x[" + v + "i]", path + " + \"[\" + " + v + "i as str + \"]\"");
        c.code += v + " += " + value + "; };";
    } else if (t.k == K.tmap) {
        let m = t as TMap;
        c.code += "let " + v + ": " + ty + " = {}; foreach (" + v + "k in keys(" + v + "x)) {";
        let value = self(c, m.of, v + "x[" + v + "k]!", path + " + \".\" + " + v + "k");
        c.code += v + "[" + v + "k] = " + value + "; };";
    } else if (t.k == K.tbyte) {
        codec_guard(c, v + "x < 0 || " + v + "x > 255", path, ty);
        c.code += "let " + v + " = " + v + "x as byte;";
    } else { return v + "x"; };
    v
};

def codec_call(t: Type, arg: Node, decode: bool, ln: long, col: long) -> Node {
    if (!codec_supported(t, 0)) {
        return { eid: 0, k: K.err, msg: "unsupported JSON conversion type: " + types.tstr(t), line: ln, col: col };
    };
    let c: Codec = { code: [], seq: 0 };
    let ty = types.tstr(t);
    if (decode) {
        c.code += "def (input: json.Val) -> { value: " + ty + " } | { error: json.DecodeError } {";
        let value = codec_decode(c, t, "input", "\"$\"");
        c.code += "let decoded = { value: " + value + " }; decoded }";
    } else {
        c.code += "def (input: " + ty + ") -> json.Val {";
        let value = codec_encode(c, t, "input");
        c.code += value + " }";
    };
    let tokens = lexer.tokenize(join(c.code, " "));
    for i in 0..len(tokens) {
        let token = tokens[i];
        token.line = ln;
        token.col = col;
        // These references are generated by the codec, not names looked
        // up in the caller. A module alias must not hide or redirect them.
        if (token.t == K.id && token.v == "json" && tokens[i + 1].v == ".") { token.v = "#json"; };
    };
    let fn = parser.parse_expr(tokens, 0);
    { eid: 0, k: K.call, callee: fn.node, args: [arg], names: [], order: [], line: ln, col: col }
};

export { codec_call };
