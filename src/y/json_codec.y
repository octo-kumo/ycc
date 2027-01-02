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
    // Capture-free helpers shared by the fields of this conversion.
    defs: [str], shared: { str => bool },
    // Nested codecs can call jcR, so their definitions follow it.
    nested: [str], uses: { str => long },
    // Tokens the text names as jcL0, jcL1, ...: strings and other literals.
    lits: [{ t: long, v: str }],
    // The recursive types, each a branch of the function jcR.
    again: [TRef],
    // Whether the text goes into jcR.
    inside: bool
};

// Mark before emitting a definition: nested records can request the same
// helper. Use a map, since the hosted bootstrap subset has no set methods.
def codec_first(c: Codec, name: str) -> bool {
    if name in c.shared { return false }
    c.shared[name] = true;
    true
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

// Two written occurrences of {Color => long} have different type nodes.
// Share their loop, but not across different record/enum identities: even
// structurally equal records can have different defaults or field order.
def codec_part(t: Type) -> str {
    if t.k in [K.tbool, K.tlong, K.tf32, K.tfloat, K.tbyte, K.tstr] && types.type_identity(t) == "" {
        return "k" + t.k as str;
    };
    type_text(t)
};

def codec_collection(t: Type) -> str {
    if types.type_identity(t) != "" { return "jcCollection" + type_text(t); };
    if t.k == K.tarr { return "jcArray" + codec_part((t as TOf).of); };
    let m = t as TMap;
    "jcMap" + codec_part(m.key) + "_" + codec_part(m.of)
};

// Required primitive fields whose json.as_* result needs no further checks.
def codec_scalar(f: Field) -> str {
    if f.opt || f.init != none || !(f.typ.k in [K.tlong, K.tfloat, K.tbool, K.tstr]) { return ""; };
    if types.type_identity(f.typ) != "" { return ""; };
    types.tstr(f.typ)
};

// These fields can be read by a non-recursive helper. Plain enums still
// distinguish an absent key from an invalid case (including null).
def codec_reader_kind(f: Field) -> str {
    if !f.opt && f.init == none && f.typ.k == K.tunion && plain_enum(f.typ) {
        return type_text(f.typ);
    };
    codec_scalar(f)
};

// `seen` holds the recursive types around t. Count candidate helpers while
// validating the schema, so a collection used just once stays inline.
def codec_supported(t: Type, seen: [str], uses: { str => long }) -> bool {
    if (t.k == K.tref) {
        let r = t as TRef;
        if (r.tmp in seen) { return true; };
        return r.to.k != K.tunk && self(r.to, seen + r.tmp, uses);
    };
    if (len(seen) > 64) { return false; };
    if (t.k == K.trec) {
        let r = t as TRec;
        if !len(r.fields) { return true; };
        // A nested record has one body even when several fields use it.
        if !len(seen) {
            let name = "jcRecord" + type_text(t);
            if name in uses { return true; };
            uses[name] = 1;
        };
        foreach (f in r.fields) {
            if (f.name.starts_with("$") || !self(f.typ, seen, uses)) { return false; };
            if !len(seen) {
                let method = codec_reader_kind(f);
                if method != "" {
                    // The first use pays for the typed reader itself.
                    if method in uses { uses["jcRepeats"] = (uses["jcRepeats"] ?? 0) + 1; };
                    uses[method] = (uses[method] ?? 0) + 1;
                };
            };
        };
        return true;
    };
    if !len(seen) && (t.k == K.tarr || t.k == K.tmap) {
        let name = codec_collection(t);
        uses[name] = (uses[name] ?? 0) + 1;
    };
    if (t.k == K.tarr || t.k == K.topt) {
        let a = t as TOf;
        return self(a.of, seen, uses);
    };
    if (t.k == K.tmap) {
        let m = t as TMap;
        return (m.key.k == K.tstr || plain_enum(m.key)) && self(m.of, seen, uses);
    };
    if (types.enum_name(t) != "") { return types.union_parts(t).all((m) => codec_supported(types.unfold(m), seen, uses)); };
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

// Both .name() and parsing a case name lower to one test per case. Emit
// those tests only once per enum, including when it is also a map key.
def enum_name_call(c: Codec, t: Type, x: str) -> str {
    let ty = type_text(types.unfold(t));
    let name = "jcName" + ty;
    if codec_first(c, name) {
        c.defs += "def " + name + "(v: " + ty + ") -> str { v.name() };";
    };
    name + "(" + x + ")"
};

// Keep the map insertion machinery in one place even when many record
// helpers build objects.
def codec_put(c: Codec, obj: str, key: str, value: str, method: str = "") -> void {
    if codec_first(c, "jcPut") {
        c.defs += "def jcPut(o: {str => json.Val}, k: str, v: json.Val) -> void { o[k] = v; };";
    };
    let put = "jcPut" + method;
    if method != "" && codec_first(c, put) {
        let wrap = method == "long" ? "num" : method == "float" ? "real" : method == "bool" ? "boolean" : "str";
        c.defs += "def " + put + "(o: {str => json.Val}, k: str, v: " + method + ") -> void { jcPut(o, k, json." + wrap + "(v)); };";
    };
    c.code += put + "(" + obj + ", " + key + ", " + value + ");";
};

def codec_encode(c: Codec, t: Type, x: str, root: bool = false) -> str {
    if (t.k == K.tstr) { return "json.str(" + x + ")"; };
    if (t.k == K.tbool) { return "json.boolean(" + x + ")"; };
    if (t.k == K.tfloat || t.k == K.tf32) { return "json.real(" + x + ")"; };
    if (t.k == K.tlong || t.k == K.tbyte) { return "json.num(" + x + ")"; };
    if (t.k == K.tref) {
        let i = codec_again(c, t as TRef) as str;
        return "jcR(" + i + ", jcp" + i + ": " + x + ")";
    };
    if (plain_enum(t)) { return "json.str(" + enum_name_call(c, t, x) + ")"; };
    let helper = nested_helper(c, t, false, root);
    if helper != "" { return helper + "(" + x + ")"; };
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
            codec_put(c, v + "o", "\"" + types.case_name(of) + "\"", value);
            c.code += v + " = json.object(" + v + "o); } else";
        };
        c.code += bare ? "{ " + v + " = json.str(" + v + "x.name()); };" : "{ };";
        return v;
    };
    c.code += "let " + v + " = json.obj();";
    if (t.k == K.tmap) {
        let m = t as TMap;
        c.code += "for " + v + "k, " + v + "x in " + x + " {";
        let value = self(c, m.of, v + "x");
        let key = m.key.k == K.tstr ? v + "k" : enum_name_call(c, m.key, v + "k");
        codec_put(c, v, key, value);
        c.code += "};";
    } else {
        let r = t as TRec;
        foreach (f in r.fields) {
            // Fuse conversion and insertion only when enough fields share
            // the wrapper to pay for another function.
            let method = codec_scalar(f);
            if (c.uses[method] ?? 0) < 8 { method = ""; };
            let value = x + "." + f.name;
            if method == "" { value = self(c, f.typ, value); };
            codec_put(c, v, "\"" + f.name + "\"", value, method);
        };
    };
    "json.object(" + v + ")"
};

// jcR returns a record with an optional error; ordinary decoders share a
// single constructor for the error arm of their Result.
def codec_fail(c: Codec, path: str, expected: str) -> str {
    if c.inside { return "return { error: { path: " + path + ", expected: " + expected + " } };"; };
    if codec_first(c, "jcBad") {
        c.defs += "def jcBad(path: str, expected: str) -> { error: json.DecodeError } { { error: { path, expected } } };";
    };
    "return jcBad(" + path + ", " + expected + ");"
};

// Paths are expressions, evaluated only on the error branch.
def codec_guard(c: Codec, condition: str, path: str, expected: str) -> void {
    c.code += "if (" + condition + ") { " + codec_fail(c, path, lit_text(c, K.str, expected)) + " };";
};

// What a case may be written as: `"Red", "Green" or {"Id": ...}`.
def enum_forms(t: Type) -> str {
    let forms: [str] = [];
    foreach (m in types.union_parts(t)) {
        let name = "\"" + types.case_name(types.unfold(m)) + "\"";
        forms += types.case_needs(m) == "" ? name : "{" + name + ": ...}";
    };
    if (len(forms) > 12) { forms = forms[:11] + ((len(forms) - 11) as str + " more"); };
    if (len(forms) < 2) { return join(forms, ""); };
    join(forms[:len(forms) - 1], ", ") + " or " + forms[len(forms) - 1]
};

// Look up an enum by name, whether in a value or a map key.
def enum_from_name(c: Codec, t: Type, name: str) -> str {
    let ty = type_text(t);
    let parse = "jcCase" + ty;
    if codec_first(c, parse) {
        c.defs += "def " + parse + "(s: str) -> " + ty + "? {";
        let parts = types.union_parts(t);
        // Keep the first (often default) case cheap. For a longer tail of
        // unit cases share one compare loop. The two local, nonescaping
        // arrays each fit the 512-byte frame-object limit (32 + 60 * 8).
        // Payload cases must construct their defaults only on a match.
        let table = len(parts) >= 16 && len(parts) <= 61 && plain_enum(t);
        let names: [str] = [];
        let values: [str] = [];
        for i in 0..len(parts) {
            let m = parts[i];
            if types.case_needs(m) != "" { continue; };
            let label = "\"" + types.case_name(types.unfold(m)) + "\"";
            let value = "({} as " + type_text(m) + ") as " + ty;
            if table && i > 0 {
                names += label;
                values += value;
            } else {
                c.defs += "if (s == " + label + ") { return some(" + value + "); };";
            };
        };
        if table {
            c.defs += "let names = [" + join(names, ", ") + "]; let items = [" + join(values, ", ") + "];";
            c.defs += "for i in 0..len(names) { if s == names[i] { return some(items[i]); }; };";
        };
        c.defs += "none };";
    };
    parse + "(" + name + ")"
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

// A long structural spelling repeats the whole schema at every enclosing
// array, map and record. Prefer a declared record name once the shape no
// longer fits on a diagnostic line. Keep short and anonymous shapes intact.
def codec_expected(t: Type) -> str {
    let shown = types.tstr(t);
    if len(shown) <= 120 { return shown; };
    if t.k == K.trec {
        let name = types.generic_text(types.type_identity(t));
        if name != "" && !name.starts_with("~") && !name.starts_with("!") && !name.contains("$") { return name; };
    };
    if t.k == K.tarr { return "[" + self((t as TOf).of) + "]"; };
    if t.k == K.topt { return self((t as TOf).of) + "?"; };
    if t.k == K.tmap {
        let m = t as TMap;
        return "{" + types.tstr(m.key) + " => " + self(m.of) + "}";
    };
    shown
};

// On large schemas, let the scalar readers share the record's guard.
// The first failure saves its diagnostic. Later scalar calls skip the
// lookup and return placeholders; no partial record can escape.
const READER = "{o: json.Val, path: str, expected: str}";
const READER_GUARD = "if len(reader.path) { return jcError(reader); };";

def codec_path(c: Codec) -> void {
    if codec_first(c, "jcPath") {
        c.defs += "def jcPath(k: str) -> str { \"$.\" + k };";
    };
};

def codec_reader(c: Codec, expected: str) -> void {
    codec_path(c);
    if codec_first(c, "jcError") {
        let bad = codec_fail(c, "r.path", "r.expected");
        c.defs += "def jcField(o: json.Val, k: str) -> json.Val { json.field(o, k) ?? json.nul() };";
        c.defs += "def jcOpen(o: json.Val, expected: str) -> " + READER + " { if o is json.Object { return {o, path: \"\", expected: \"\"}; }; {o, path: \"$\", expected} };";
        c.defs += "def jcError(r: " + READER + ") -> { error: json.DecodeError } { " + bad + " };";
    };
    c.code += "let reader = jcOpen(input, " + lit_text(c, K.str, expected) + ");";
};

def codec_read(c: Codec, f: Field, method: str) -> str {
    let read = "jcRead" + method;
    if codec_first(c, read) {
        let value = "";
        let zero = "0";
        if f.typ.k == K.tunion {
            // "" is never a case name. Remember why parsing failed when
            // the key itself was absent, rather than reporting enum forms.
            if codec_first(c, "jcEnumKey") {
                c.defs += "def jcEnumKey(r: " + READER + ", k: str, missing: str) -> str { if let some(v) = json.field(r.o, k) { if let json.Str s = v { return s.s; }; } else { r.expected = missing; }; \"\" };";
            };
            let missing = lit_text(c, K.str, codec_expected(f.typ));
            let invalid = lit_text(c, K.str, enum_forms(f.typ));
            let parse = enum_from_name(c, f.typ, "jcEnumKey(r, k, " + missing + ")");
            zero = "(({} as " + type_text(types.union_parts(f.typ)[0]) + ") as " + method + ")";
            value = "let x = " + parse + "; if x != none { return x!; }; if !len(r.expected) { r.expected = " + invalid + "; };";
        } else {
            value = "let x = json.as_" + method + "(v); if x != none { return x!; };";
            if method == "float" { zero = "0.0"; };
            if method == "bool" { zero = "false"; value = "if let json.Bool x = v { return x.b; };"; };
            if method == "str" { zero = "\"\""; value = "if let json.Str x = v { return x.s; };"; };
            value = "let v = jcField(r.o, k); " + value + " r.expected = \"" + method + "\";";
        };
        c.defs += "def " + read + "(r: " + READER + ", k: str) -> " + method + " { if len(r.path) { return " + zero + "; }; " + value + " r.path = jcPath(k); " + zero + " };";
    };
    read + "(reader, \"" + f.name + "\")"
};

// The fields of a record or case. A reader holds the original Val; the
// inline path already has the object's members.
def codec_fields(c: Codec, all: [Field], o: str, path: str, reader: bool = false) -> str {
    let fields: [str] = [];
    let tail = len(all);
    if reader {
        while tail > 0 && codec_reader_kind(all[tail - 1]) != "" { tail--; };
    };
    let pending = reader;
    for i in 0..len(all) {
        let f = all[i];
        if reader {
            let method = codec_reader_kind(f);
            if method != "" {
                let call = codec_read(c, f, method);
                // Only the trailing reads can run in the record literal.
                // Earlier groups must finish before the next non-scalar.
                if i < tail {
                    let v = codec_name(c);
                    c.code += "let " + v + " = " + call + ";";
                    call = v;
                };
                fields += f.name + ": " + call;
                pending = true;
                continue;
            };
            if pending { c.code += READER_GUARD; pending = false; };
        };
        let here = path + " + \"." + f.name + "\"";
        // Share the actual lookup key instead of storing a second "$.key".
        if path == "\"$\"" {
            codec_path(c);
            here = "jcPath(\"" + f.name + "\")";
        };
        // Missing and null agree for optional fields and required scalars,
        // arrays, maps and records. Required T?, defaults, enum names and
        // recursive aliases distinguish a missing key from an explicit null.
        if f.opt || (f.init == none && !(f.typ.k in [K.topt, K.tunion, K.tref])) {
            if !reader && codec_first(c, "jcGet") {
                c.defs += "def jcGet(o: {str => json.Val}, k: str) -> json.Val { o[k] ?? json.nul() };";
            };
            let arg = (reader ? "jcField(" : "jcGet(") + o + ", \"" + f.name + "\")";
            // An option inspects the tag before decoding the payload.
            if f.opt {
                let bound = codec_name(c);
                c.code += "let " + bound + " = " + arg + ";";
                arg = bound;
            };
            fields += f.name + ": " + codec_decode(c, f.typ, arg, here);
            continue;
        };
        if !reader && codec_first(c, "jcFind") {
            c.defs += "def jcFind(o: {str => json.Val}, k: str) -> json.Val? { o[k] };";
        };
        let key = codec_name(c);
        c.code += "let " + key + (reader ? " = json.field(" : " = jcFind(") + o + ", \"" + f.name + "\");";
        if (f.init != none) {
            let plain = litt.lit_decode(f.init!);
            c.code += "let " + key + "v: " + type_text(f.typ) + " = " + default_text(c, plain, f.typ) + "; if (" + key + " != none) {";
            let value = codec_decode(c, f.typ, key + "!", here);
            c.code += key + "v = " + value + "; };";
            fields += f.name + ": " + key + "v";
            continue;
        };
        codec_guard(c, key + " == none", here, codec_expected(f.typ));
        fields += f.name + ": " + codec_decode(c, f.typ, key + "!", here);
    };
    "{ " + join(fields, ", ") + " }"
};

// Emit a body once per nested record or repeated collection. Decode
// relative to "$" so only failures need the caller's indices and map keys.
def nested_helper(c: Codec, t: Type, decode: bool, root: bool) -> str {
    if root || c.inside { return ""; };
    let name = "";
    if t.k == K.trec { name = "jcRecord" + type_text(t); }
    else if t.k == K.tmap || t.k == K.tarr {
        name = codec_collection(t);
        if (c.uses[name] ?? 0) < 2 { return ""; };
    } else { return ""; };
    if codec_first(c, name) {
        let outer = c.code;
        c.code = [];
        let body = codec_function(c, t, name, decode);
        c.nested += body + ";";
        c.code = outer;
    };
    name
};

// Array indices and child paths can be expensive string joins. Keep the
// joins out of both the success path and the per-field code.
def codec_index_path(c: Codec, path: str, i: str) -> str {
    if codec_first(c, "jcIndex") {
        c.defs += "def jcIndex(path: str, i: long) -> str { path + \"[\" + i as str + \"]\" };";
    };
    "jcIndex(" + path + ", " + i + ")"
};

def child_error(c: Codec, path: str, v: str) -> str {
    if !c.inside {
        if codec_first(c, "jcFailure") {
            let bad = codec_fail(c, "path + e.path[1:]", "e.expected");
            c.defs += "def jcFailure(path: str, e: json.DecodeError) -> { error: json.DecodeError } { " + bad + " };";
        };
        return "return jcFailure(" + path + ", " + v + ");";
    };
    if codec_first(c, "jcChild") {
        c.defs += "def jcChild(path: str, e: json.DecodeError) -> str { path + e.path[1:] };";
    };
    codec_fail(c, "jcChild(" + path + ", " + v + ")", v + ".expected")
};

// A multi-field record is disjoint from the single-field error arm. Its
// helper can return it directly, saving the success wrapper per element.
// Keep the public Result and single-field shapes (including `error`) intact.
def codec_direct(t: Type) -> bool { t.k == K.trec && len((t as TRec).fields) > 1 }

def codec_decode(c: Codec, t: Type, x: str, path: str, root: bool = false) -> str {
    let v = codec_name(c);
    let ty = type_text(t);
    let helper = nested_helper(c, t, true, root);
    if helper != "" {
        if codec_direct(t) {
            c.code += "let " + v + " = " + helper + "(" + x + "); if !(" + v + " is " + ty + ") { " + child_error(c, path, v + ".error") + " };";
        } else {
            c.code += "let " + v + " = try " + helper + "(" + x + ") catch " + v + "e => { " + child_error(c, path, v + "e") + " };";
        };
        return v;
    };
    if (t.k == K.tref) {
        let i = codec_again(c, t as TRef) as str;
        c.code += "let " + v + " = jcR(" + i + ", " + x + "); if let some(" + v + "e) = " + v + ".error { " + child_error(c, path, v + "e") + " };";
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
        let parse = "jcEnum" + ty;
        if codec_first(c, parse) {
            let lookup = enum_from_name(c, t, "text.s");
            c.defs += "def " + parse + "(a: json.Val) -> " + ty + "? { if let json.Str text = a { return " + lookup + "; }; none };";
        };
        if plain_enum(t) {
            c.code += "let " + v + " = " + parse + "(" + x + ");";
        } else {
            c.code += "let " + v + "x = " + x + "; let " + v + " = " + parse + "(" + v + "x);";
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
    let shown = codec_expected(t);
    // On x64 about eight repeated fields cover the shared setup and
    // guards. Do not add reader state to recursive branches or cases.
    if root && codec_direct(t) && (c.uses["jcRepeats"] ?? 0) >= 8 {
        codec_reader(c, shown);
        let made = codec_fields(c, (t as TRec).fields, "input", path, true);
        c.code += "let " + v + ": " + ty + " = " + made + "; " + READER_GUARD;
        return v;
    };
    let method = shown;
    if (t.k == K.tbyte) { method = "long"; };
    if (t.k == K.tf32) { method = "float"; };
    if (t.k == K.trec || t.k == K.tmap) { method = "obj"; };
    if (t.k == K.tarr) { method = "arr"; };
    c.code += "let " + v + "o = json.as_" + method + "(" + x + ");";
    codec_guard(c, "!" + v + "o", path, shown);
    // Check now, in declaration order, but unwrap only where the value is
    // consumed. A wide record then needs one live local per scalar, not two.
    if t.k in [K.tlong, K.tbool, K.tfloat, K.tstr] { return v + "o!"; };
    c.code += "let " + v + "x = " + v + "o!;";
    if (t.k == K.trec) {
        let r = t as TRec;
        let made = codec_fields(c, r.fields, v + "x", path);
        c.code += "let " + v + ": " + ty + " = " + made + ";";
    } else if (t.k == K.tarr) {
        let a = t as TOf;
        c.code += "let " + v + ": " + ty + " = []; for " + v + "i in 0..len(" + v + "x) {";
        let value = self(c, a.of, v + "x[" + v + "i]", codec_index_path(c, path, v + "i"));
        c.code += v + " += " + value + "; };";
    } else if (t.k == K.tmap) {
        let m = t as TMap;
        c.code += "let " + v + ": " + ty + " = {}; for " + v + "k, " + v + "item in " + v + "x {";
        let here = path + " + \".\" + " + v + "k";
        let key = v + "k";
        if (m.key.k != K.tstr) {
            key = v + "c!";
            c.code += "let " + v + "c = " + enum_from_name(c, types.unfold(m.key), v + "k") + ";";
            codec_guard(c, v + "c == none", here, "a key " + enum_forms(types.unfold(m.key)));
        };
        let value = self(c, m.of, v + "item", here);
        c.code += v + "[" + key + "] = " + value + "; };";
    } else if (t.k == K.tf32) {
        c.code += "let " + v + " = " + v + "x as f32;";
        // Match json.as_float: reject overflow and nonzero underflow.
        codec_guard(c, v + "x != 0.0 && " + v + " * 0.5f == " + v, path, shown);
    } else if (t.k == K.tbyte) {
        codec_guard(c, v + "x < 0 || " + v + "x > 255", path, shown);
        c.code += "let " + v + " = " + v + "x as byte;";
    };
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

// Only the outer function (anonymous) owns the helper definitions. Walking
// the recursion branches can discover further enum and field helpers.
def codec_function(c: Codec, t: Type, name: str, decode: bool) -> str {
    let ty = type_text(t);
    let head = "def " + name + "(input: ";
    let tail = "";
    if decode {
        let value = codec_decode(c, t, "input", "\"$\"", true);
        let direct = name != "" && codec_direct(t);
        head += "json.Val) -> " + (direct ? ty : "{ value: " + ty + " }") + " | { error: json.DecodeError } {";
        tail = direct ? " " + value + " }" : "let decoded = { value: " + value + " }; decoded }";
    } else {
        let value = codec_encode(c, t, "input", true);
        head += ty + ") -> json.Val {";
        tail = " " + value + " }";
    };
    if name == "" {
        let recursion = codec_recursion(c, decode);
        head += join(c.defs, " ") + recursion + join(c.nested, " ");
    };
    head + join(c.code, " ") + tail
};

def codec_call(t: Type, arg: Node, decode: bool, ln: long, col: long) -> Node {
    let uses: { str => long } = {};
    if (!codec_supported(t, [], uses)) {
        return { eid: 0, k: K.err, msg: "unsupported JSON conversion type: " + types.tstr(t), line: ln, col: col };
    };
    let c: Codec = { code: [], seq: 0, defs: [], shared: {}, nested: [], uses, lits: [], again: [], inside: false };
    let tokens = lexer.tokenize(codec_function(c, t, "", decode));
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
