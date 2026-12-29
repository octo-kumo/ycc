import bindings from "./bindings.y";
import types from "../../src/y/types.y";

// Three-digit octal escapes preserve arbitrary bytes and cannot consume
// following digits, unlike C hex escapes.
def cg_quote(s: str) -> str {
    let out = "\""
    for c in s {
        if c >= 32 && c < 127 && c != '"' && c != '\\' { out += c }
        else { out += f"\\{c:03o}" }
    }
    out + "\""
}

def cg_read(g: Cg, name: str) -> str {
    if name == "self" { return "closure" }
    g.variables[name] ?? "cg_get(env," + cg_quote(name) + ")"
}

def cg_store(g: Cg, name: str, value: str, define = false) -> str {
    if let some(local) = g.variables[name] { return f"({local}={value})" }
    let op = define ? "cg_define" : "cg_set"
    f"{op}(env,{cg_quote(name)},{value})"
}

// GNU statement expressions make left-to-right, exactly-once evaluation
// explicit even when a C helper uses an operand more than once.
type CgSequence = { setup: str, names: [str] }

def cg_temp(g: Cg) -> str {
    g.serial++
    f"v{g.serial}"
}

def cg_seq(g: Cg, values: [str]) -> CgSequence {
    let names: [str] = []
    let setup = "({"
    for value in values {
        let name = cg_temp(g)
        names += name
        setup += f"Yv *{name}={value};"
    }
    { setup, names }
}

def (seq: CgSequence) finish(body: str) -> str { seq.setup + body + ";})" }

def cg_format(value: str, typ: Type, concat = false) -> str {
    if concat && typ.k == K.tbyte { return f"ys_chr(yv_l({value}))" }
    if typ.k == K.topt { typ = (typ as TOf).of }
    if types.unsigned_word(typ) { return f"cg_u64_str({value})" }
    if types.arr_elem_of(typ).k == K.tbyte { return f"cg_bytes_str({value})" }
    if typ.k == K.tfloat { value = f"cg_float_value({value})" }
    f"ys_tostring({value})"
}

const CG_OPS = {
    "==": "EQ", "!=": "NE", "in": "IN", "+": "ADD", "-": "SUB", "*": "MUL", "/": "DIV", "%": "MOD",
    "<": "LT", ">": "GT", "<=": "LE", ">=": "GE", "&": "AND", "|": "OR", "^": "XOR",
    "<<": "SHL", ">>": "SHR", ">>>": "USHR"
};

def cg_binary(op: str, a: str, b: str, left: Type, right: Type) -> str {
    if op in ["+", "-"] && (left.k == K.tptr || right.k == K.tptr) {
        if left.k != K.tptr { return self(op, b, a, right, left) }
        let width = types.int_width(types.unfold((left as TPtr).to))
        if !width { eprintln("bootstrap: unsupported pointer element in arithmetic"); exit(1) }
        let stride = abs(width) / 8
        if right.k == K.tptr { return f"yv_long((yv_l({a})-yv_l({b}))/{stride})" }
        return f"yv_long((ylong)((uint64_t)yv_l({a}){op}(uint64_t)yv_l({b})*{stride}))"
    }
    if op == "in" && right.k == K.tmap { return f"yv_bool(yr_has({b},cg_map_key({a})))" }
    if op == "+" && (left.k == K.tstr || right.k == K.tstr) {
        if left.k in [K.tarr, K.tarrfix] { return f"ya_push(ya_slice({a},0,yv_len({a})),{b})" }
        if right.k in [K.tarr, K.tarrfix] { return f"cg_append(yav(1,{a}),{b})" }
        return f"ys_cat({cg_format(a, left, true)},{cg_format(b, right, true)})"
    }
    let lw = types.int_width(left)
    let rw = types.int_width(right)
    if (lw || left.k == K.tbool) && (rw || right.k == K.tbool) {
        let x = left.k == K.tbool ? f"yv_truth({a})" : f"yv_l({a})"
        let y = right.k == K.tbool ? f"yv_truth({b})" : f"yv_l({b})"
        if lw == 64 || rw == 64 {
            x = "(uint64_t)" + x
            y = "(uint64_t)" + y
            if op == "/" || op == "%" {
                let rem = op == "%" ? 1 : 0
                return f"cg_u64_divmod({x},{y},{rem})"
            }
        }
        if op in ["==", "!=", "<", ">", "<=", ">="] { return f"yv_bool({x}{op}{y})" }
        if op in ["+", "-", "*", "&", "|", "^"] { return f"yv_long((ylong)((uint64_t){x}{op}(uint64_t){y}))" }
    }
    let some(code) = CG_OPS[op] else { eprintln("bootstrap: unsupported binary operator ", op); exit(1) }
    f"cg_bin(CG_{code},{a},{b})"
}

def cg_box(k: long) -> str {
    if k in [K.tlong, K.tbyte, K.tint] { return "Y_LONG" }
    if k == K.tbool { return "Y_BOOL" }
    if k == K.tstr { return "Y_STR" }
    if k == K.tfloat { return "Y_FLOAT" }
    if k in [K.tarr, K.tarrfix] { return "Y_ARR" }
    if k in [K.trec, K.tmap] { return "Y_REC" }
    if k == K.tnone { return "Y_NONE" }
    ""
}

def cg_type_test(g: Cg, value: str, typ: Type) -> str {
    if typ.k == K.tunion {
        let tests: [str] = []
        for member in types.members(typ) { tests += self(g, value, member) }
        return "(" + join(tests, " || ") + ")"
    }
    if typ.k == K.trec || typ.k == K.tpat {
        // Intern the actual predicate so every use of a particular record
        // shape shares one C function. Patterns allow additional fields.
        let test = "yv_tag(v)==Y_REC"
        if typ.k == K.trec {
            let fields = (typ as TRec).fields
            test += f" && v->u.r.len=={len(fields)}"
            for field in fields {
                let key = cg_quote(field.name)
                let box = cg_box(types.unfold(field.typ).k)
                if box != "" && box != "Y_NONE" { test += f" && yv_tag(cg_field(v,{key}))=={box}" }
                else { test += f" && yr_has(v,{key})" }
            }
        } else {
            for name in (typ as TPat).names { test += f" && yr_has(v,{cg_quote(name)})" }
        }
        if !(test in g.shapes) { g.shapes[test] = f"cg_shape_{len(g.shapes)}" }
        return g.shapes[test]! +"(" + value + ")"
    }
    let box = cg_box(typ.k)
    if !box { eprintln("bootstrap: unsupported type test ", ktag(typ.k)); exit(1) }
    f"yv_tag({value})=={box}"
}

def cg_convert(g: Cg, n: Narrow, value: str) -> str {
    let target = types.unfold(n.typ)
    let source = cg_type(g, n.e)
    let checked = n.k == K.convert ? 1 : 0
    if target.k == K.tstr {
        let actual = types.unfold(checked_type(g.unit, n.e))
        if !checked || actual.k != K.tunion || !types.members(actual).some(t => t.k == K.tstr) {
            return cg_format(value, source)
        }
    }
    if source.k == K.tunion || target.k in [K.trec, K.tunion] {
        let seq = cg_seq(g, [value])
        let x = seq.names[0]
        return seq.finish(f"cg_member({x},{cg_type_test(g, x, target)},{checked})")
    }
    let width = types.int_width(target)
    if width || target.k == K.tfloat {
        if source.k == K.tfloat { value = f"cg_float_value({value})" }
        if !checked && width && types.int_width(source) { return f"cg_wrap({value},{width})" }
        let unsigned = types.unsigned_word(source) ? 1 : 0
        return f"cg_number({value},{width},{unsigned},{checked})"
    }
    if source.k == target.k { return value }
    eprintln("bootstrap: unsupported conversion to ", ktag(target.k), " at ", n.line, ":", n.col)
    exit(1)
    ""
}
