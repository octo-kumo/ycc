// Layouts are checked types. No editor operation follows an address.
import tags from "../tags.y"
import type_nodes from "../type_nodes.y"
import types from "../types.y"
import rename from "../rename.y"
import scan from "./scan.y"

def layout_named(name: str) -> Type {
    for alias in rename.rn_types_out_get() {
        if alias.name == name { return types.unfold(alias.typ) }
    }
    { k: K.tnone }
}

// A declaration has no Dot node. Use the enclosing type name only for
// direct members of a packed/bits declaration, never a nearby record.
def field_owner(src: str, spans: [Span], off: long) -> Type {
    let i = spans.length - 1
    while i >= 0 && spans[i].off >= off { i-- }
    let forms = ["packed", "bits"]
    let depth = 0
    while i >= 0 {
        let w = src[spans[i].off:spans[i].end]
        if w == "}" { depth++ }
        if w == "{" {
            if depth == 0 {
                let k = i - 1
                if k >= 1 && src[spans[k-1].off:spans[k-1].end] == "bits" { k-- }
                if k >= 3 && src[spans[k].off:spans[k].end] in forms &&
                    src[spans[k-1].off:spans[k-1].end] == "=" && src[spans[k-3].off:spans[k-3].end] == "type" {
                    return layout_named(src[spans[k-2].off:spans[k-2].end])
                }
                break
            }
            depth--
        }
        if depth == 0 && w == ";" { break }
        i--
    }
    { k: K.tnone }
}

def field_detail(pk: Type, f: Field) -> str {
    let offset = types.pack_offset(pk, f.name)
    let t = types.unfold(f.typ)
    if (pk as TPack).bk != 0 {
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
    let kind = pkt.bk != 0 ? "bits (little-endian, LSB first)" : "packed"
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

export { layout_named, field_owner, field_detail, layout_description }
