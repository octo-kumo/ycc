// A portable signature is part of the *reference* to a bridge, not part
// of a machine instruction. It survives unit caching, dead stripping and
// std packing; assignment to registers happens only at final link.
// Return type first, then arguments. R...E is a natural-layout C record.
// Integers use c/s/i/l for signed and C/S/I/L for unsigned, f/d for FP.
import tags from "./tags.y";
import parser from "./parser.y";

def c_scalar(t: Type) -> str {
    if t.k == K.tlong { return "l" }
    if t.k == K.tbyte { return "C" }
    if t.k == K.tbool { return "b" }
    if t.k == K.tfloat { return "d" }
    if t.k == K.tf32 { return "f" }
    if t.k == K.tint {
        let it = t as TInt;
        if !it.be {
            if it.w == 1 { return it.sg ? "c" : "C" }
            if it.w == 2 { return it.sg ? "s" : "S" }
            if it.w == 4 { return it.sg ? "i" : "I" }
            if it.w == 8 { return it.sg ? "l" : "L" }
        }
    }
    ""
}

def c_shape(t: Type, depth: long = 0) -> str {
    if depth > 16 { return "" }
    if t.k == K.tptr {
        let to = (t as TPtr).to;
        if to.k == K.tvoid || to.k == K.tref || to.k == K.tpack || c_scalar(to) != "" { return "p" }
        if to.k == K.tptr && self(to, depth + 1) != "" { return "p" }
        return ""
    }
    if t.k != K.tpack { return c_scalar(t) }
    let rec = t as TPack;
    if rec.bk != 0 || !len(rec.fields) { return "" }
    let out = "R";
    for field in rec.fields {
        let elem = field.typ;
        let count = 1;
        if elem.k == K.tarrfix {
            let arr = elem as TFix;
            count = arr.n;
            elem = arr.of;
        }
        let part = self(elem, depth + 1);
        if part == "" || field.opt || count < 1 || count > 128 || len(out) + count * len(part) > 129 { return "" }
        for i in 0..count { out += part }
    }
    out + "E"
}

def c_signature(args: [Type], ret: Type) -> str {
    let out = ret.k == K.tvoid ? "v" : c_shape(ret);
    if out == "" { return "" }
    for arg in args {
        let code = c_shape(arg);
        if code == "" { return "" }
        out += "_" + code
    }
    // Bound the native spill and scratch areas. The bridge probes large
    // frames even when ordinary Y stack-clash checking is off.
    len(out) <= 512 ? out : ""
}

def c_name(s: str) -> bool {
    if !len(s) { return false }
    for i, c in s {
        if !(c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' || c == '_' || i > 0 && c >= '0' && c <= '9') {
            return false
        }
    }
    // The optional header is usable from C and C++. Reserve the names
    // it introduces, along with implementation-reserved identifiers.
    if s.starts_with("__") || (s[0] == '_' && len(s) > 1 && s[1] >= 'A' && s[1] <= 'Z') { return false }
    if (s.starts_with("int") || s.starts_with("uint")) && s.ends_with("_t") { return false }
    if (s.starts_with("INT") || s.starts_with("UINT")) &&
    (s.ends_with("_MIN") || s.ends_with("_MAX") || s.ends_with("_C")) { return false };
    !(s in ["auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum",
        "extern", "float", "for", "goto", "if", "inline", "int", "long", "register", "restrict", "return",
        "short", "signed", "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void",
        "volatile", "while", "bool", "true", "false", "alignas", "alignof", "and", "and_eq", "asm", "bitand",
        "bitor", "catch", "char8_t", "char16_t", "char32_t", "class", "compl", "concept", "consteval",
        "constexpr", "constinit", "const_cast", "co_await", "co_return", "co_yield", "decltype", "delete",
        "dynamic_cast", "explicit", "export", "friend", "mutable", "namespace", "new", "noexcept", "not",
        "not_eq", "nullptr", "operator", "or", "or_eq", "private", "protected", "public", "reinterpret_cast",
        "requires", "static_assert", "static_cast", "template", "this", "thread_local", "throw", "try",
        "typeid", "typename", "using", "virtual", "wchar_t", "xor", "xor_eq", "SIZE_MAX", "PTRDIFF_MAX",
        "PTRDIFF_MIN", "WCHAR_MIN", "WCHAR_MAX", "WINT_MIN", "WINT_MAX", "SIG_ATOMIC_MIN", "SIG_ATOMIC_MAX"])
}

export { c_scalar, c_shape, c_signature, c_name };
