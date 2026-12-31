// Intrinsic type members for completion, hover and signature help, derived
// directly from language_schema.y so the checker and editor never drift.
import types from "../types.y";
import langschema from "../language_schema.y";

type ArrayHelp = { name: str, signature: str, doc: str, resizes: bool, property: bool };

def ah_is_letter(c: byte) -> bool { (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' }

// Replace a single uppercase type variable (e.g. `T`, `K`, `V`) as a whole word.
def ah_subst_var(signature: str, vch: byte, rep: str) -> str {
    let out = "";
    for i in 0..len(signature) {
        let c = signature[i];
        let prev = if i > 0 { signature[i - 1] } else { ' ' };
        let next = if i + 1 < len(signature) { signature[i + 1] } else { ' ' };
        let alone = !ah_is_letter(prev) && !ah_is_letter(next);
        out += if c == vch && alone { rep } else { chr(c) }
    }
    out
}

def with_element(signature: str, elem: str) -> str { ah_subst_var(signature, 'T', elem) }

def ah_with_kv(signature: str, ks: str, vs: str) -> str {
    ah_subst_var(ah_subst_var(signature, 'K', ks), 'V', vs)
}

def element_of(t: Type) -> Type? {
    if t.k == K.tarr { return some((t as TOf).of) }
    if t.k == K.tarrfix { return some((t as TFix).of) }
    none
}

/** The members of an array or view type, with its own element type in each signature. */
def array_members(t: Type) -> [ArrayHelp] {
    let out: [ArrayHelp] = [];
    if t.k == K.tview {
        let v = t as TFix;
        let elem = tstr(v.of);
        out += view_help(elem);
        if v.n == 2 {
            out += { name: "at", signature: "at(row: long, col: long, pad: " + elem + ") -> " + elem, doc: "Return the pad value outside the view, including empty axes.", resizes: false, property: false };
            out += { name: "clamped", signature: "clamped(row: long, col: long) -> " + elem, doc: "Clamp each index to a nonempty axis.", resizes: false, property: false };
        }
    }
    if let some(elem) = element_of(t) {
        let es = tstr(elem);
        if !types.is_readonly(t) && types.view_rank(elem) == 0 {
            out += { name: "ptr", signature: "*" + es, doc: "Raw pointer to the first element.", resizes: false, property: true };
        }
        out += view_help(es);
        for spec in langschema.ARRAY_METHOD_SPECS {
            if spec.resizes && t.k == K.tarrfix { continue }
            if spec.name == "flat" && element_of(elem) == none { continue }
            out += { name: spec.name, signature: with_element(spec.signature, es), doc: spec.doc, resizes: spec.resizes, property: spec.property }
        }
    }
    out
}

def view_help(elem: str) -> ArrayHelp {
    { name: "view", signature: "view(shape: [long; N]) -> Result<View[" + elem + "; N], ShapeError>",
      doc: "Alias these elements in C order. Rank is static; one extent may be -1.", resizes: false, property: false }
}

// Methods and properties checked directly rather than resolved to a user declaration.
def intrinsic_members(t: Type) -> [ArrayHelp] {
    let u = types.unfold(t);
    if u.k == K.twork {
        let out: [ArrayHelp] = [];
        for key in ["global", "local", "group", "size"] {
            for axis in ["x", "y", "z"] {
                let name = key + "_" + axis;
                let what = key == "size" ? "workgroup size" : key + " coordinate";
                out += { name, signature: name + "() -> long", doc: "The " + what + " on the " + axis + " axis.", resizes: false, property: false };
            }
        }
        for elem in ["f32", "i32", "u32"] {
            let name = "shared_" + elem;
            out += { name, signature: name + "(count: long) -> [" + elem + "]", doc: "Group-local storage with a constant element count.", resizes: false, property: false };
        }
        out += { name: "barrier", signature: "barrier() -> void", doc: "Synchronize every lane of this group, including edge lanes.", resizes: false, property: false };
        return out
    }
    if u.k == K.tshape {
        return [{ name: "code", signature: "long", doc: "Shape error code (0 = ok, 1 = negative extent, 2 = multiple inferred dims, 3 = overflow, 4 = element count mismatch).", resizes: false, property: true }]
    }
    if u.k == K.tmap {
        let mp = u as TMap;
        let ks = tstr(mp.key);
        let vs = tstr(mp.of);
        let out: [ArrayHelp] = [{ name: "length", signature: "long", doc: "Number of entries in the map.", resizes: false, property: true }];
        for spec in langschema.MAP_METHOD_SPECS {
            out += { name: spec.name, signature: ah_with_kv(spec.signature, ks, vs), doc: spec.doc, resizes: spec.resizes, property: spec.property }
        }
        return out
    }
    if u.k == K.tset {
        let s = u as TOf;
        let es = tstr(s.of);
        let out: [ArrayHelp] = [{ name: "length", signature: "long", doc: "Number of elements in the set.", resizes: false, property: true }];
        for spec in langschema.SET_METHOD_SPECS {
            out += { name: spec.name, signature: with_element(spec.signature, es), doc: spec.doc, resizes: spec.resizes, property: spec.property }
        }
        return out
    }
    if u.k == K.tstr {
        return [{ name: "length", signature: "long", doc: "Byte length of the string.", resizes: false, property: true }]
    }
    if u.k == K.tunion {
        let parts = types.try_parts(u);
        if parts.err.k != K.tnone {
            let arg = parts.ok.k == K.tvoid ? "" : tstr(parts.ok);
            let signature = "fold((" + arg + ") -> U, (" + tstr(parts.err_payload) + ") -> U) -> U";
            return [{ name: "fold", signature, doc: "Call exactly one of the success and error handlers.", resizes: false, property: false }]
        }
    }
    array_members(u)
}

def intrinsic_member(t: Type, name: str) -> ArrayHelp? { intrinsic_members(t).find(m => m.name == name) }

export { ArrayHelp, array_members, intrinsic_members, intrinsic_member };
