// Layouts are checked types. No editor operation follows an address.
import tags from "../tags.y"
import type_nodes from "../type_nodes.y"
import types from "../types.y"
import rename from "../rename.y"
import scan from "./scan.y"
import scope from "./scope.y"

def layout_named(name: str) -> Type {
    if name == "" { return { k: K.tnone } }
    for alias in rename.rn_types_out_get() {
        if alias.name == name { return types.unfold(alias.typ) }
    }
    { k: K.tnone }
}

// A declaration has no Dot node. Use the enclosing type name only for
// direct members of a packed/bits/value declaration, never a nearby record.
def field_owner_name(src: str, spans: [Span], off: long) -> str {
    let i = spans.length - 1
    while i >= 0 && spans[i].off >= off { i-- }
    i = scope.scope_prev_code(spans, i + 1)
    if i < 0 || (src[spans[i].off] != '{' && src[spans[i].off] != ',') { return "" }
    let forms = ["packed", "value", "bits"]
    let depth = 0
    while i >= 0 {
        let w = src[spans[i].off:spans[i].end]
        if w == "}" { depth++ }
        if w == "{" {
            if depth == 0 {
                let k = scope.scope_prev_code(spans, i)
                let eq = scope.scope_prev_code(spans, k)
                if eq >= 0 && scope.scan_word(src, spans[eq]) == "bits" {
                    k = eq
                    eq = scope.scope_prev_code(spans, k)
                }
                let name = scope.scope_prev_code(spans, eq)
                let kw = scope.scope_prev_code(spans, name)
                if kw >= 0 && scope.scan_word(src, spans[k]) in forms &&
                    src[spans[eq].off:spans[eq].end] == "=" && scope.scan_word(src, spans[kw]) == "type" {
                    return scope.scan_word(src, spans[name])
                }
                break
            }
            depth--
        }
        if depth == 0 && w == ";" { break }
        i--
    }
    ""
}

def field_detail(pk: Type, f: Field) -> str {
    let offset = types.pack_offset(pk, f.name)
    let t = types.unfold(f.typ)
    if (pk as TPack).bk > 0 {
        let width = (t as TInt).w
        let last = offset + width - 1
        return f.name + ": " + (width == 1 ? "bit " + offset as str : width as str + " bits, range " + offset as str + ".." + last as str)
    }
    let width = types.pack_field_size(t)
    let order = ""
    if width > 1 && types.pack_scalar_size(t) > 0 {
        order = t.k == K.tint && (t as TInt).be ? ", big-endian" : ", little-endian"
    }
    f.name + ": " + types.tstr(f.typ) + " @ byte " + offset as str + ", " + width as str + " B" + order
}

def layout_description(t: Type, key: str, base: long?) -> str {
    let pk = types.pack_of(t)
    if pk.k != K.tpack || types.pack_bad(pk) != "" { return "" }
    let pkt = pk as TPack
    let size = types.pack_size(pk)
    let kind = pkt.bk > 0 ? "bits (little-endian, LSB first)" : (pkt.bk < 0 ? "value" : "packed")
    if types.unfold(t).k == K.tmmio { kind = "volatile MMIO" }
    let text = kind + ", " + size as str + " B"
    if base != none {
        let address = base!
        text += f", initial base 0x{address:x}"
    }
    if key != "" && types.pack_offset(pk, key) < 0 { return "" }
    for field in pkt.fields {
        if field.name != "_" && (key == "" || field.name == key) {
            text += "\n" + field_detail(pk, field)
        }
    }
    text
}

export { layout_named, field_owner_name, field_detail, layout_description }
