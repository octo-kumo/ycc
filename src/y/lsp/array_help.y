// Array members for completion, hover and signature help. `T` stands for the
// element type. The checker (types.y, the array methods) decides what is legal;
// t014_strm asks it about every entry here.
import types from "../types.y";

type ArrayHelp = { name: str, signature: str, doc: str, resizes: bool };

const ARRAY_HELP: [ArrayHelp] = [
    { name: "map", signature: "map((T, long) -> U) -> [U]", doc: "A new array of what the function returns for each element.", resizes: false },
    { name: "filter", signature: "filter((T, long) -> bool) -> [T]", doc: "A new array of the elements the function accepts.", resizes: false },
    { name: "reduce", signature: "reduce((U, T) -> U, U) -> U", doc: "Combine the elements into one value, from the second argument on.", resizes: false },
    { name: "foreach", signature: "foreach((T, long) -> void) -> void", doc: "Call the function with each element and its index.", resizes: false },
    { name: "find", signature: "find((T, long) -> bool) -> T?", doc: "The first element the function accepts, or none.", resizes: false },
    { name: "index", signature: "index(T) -> long", doc: "The position of a value, or -1.", resizes: false },
    { name: "all", signature: "all((T, long) -> bool) -> bool", doc: "Whether the function accepts every element.", resizes: false },
    { name: "some", signature: "some((T, long) -> bool) -> bool", doc: "Whether the function accepts at least one element.", resizes: false },
    { name: "sort", signature: "sort((T, T) -> long) -> [T]", doc: "Sort in place. The function returns a negative number, 0 or a positive one.", resizes: false },
    { name: "sorted", signature: "sorted((T, T) -> long) -> [T]", doc: "A sorted copy. The function returns a negative number, 0 or a positive one.", resizes: false },
    { name: "push", signature: "push(T) -> long", doc: "Add a value at the end. Returns the new length.", resizes: true },
    { name: "enq", signature: "enq(T) -> long", doc: "Alias for push: add a value at the end. Returns the new length.", resizes: true },
    { name: "pop", signature: "pop() -> T?", doc: "Remove and return the last element, or none when empty.", resizes: true },
    { name: "shift", signature: "shift() -> T?", doc: "Remove and return the first element, or none when empty.", resizes: true },
    { name: "deq", signature: "deq() -> T?", doc: "Alias for shift: remove and return the first element, or none when empty.", resizes: true },
    { name: "peek", signature: "peek() -> T?", doc: "Return the last element without removing it, or none when empty.", resizes: false },
    { name: "unshift", signature: "unshift(T) -> long", doc: "Add a value at the start. Returns the new length.", resizes: true },
    { name: "insert", signature: "insert(long, T) -> void", doc: "Put a value at an index and move the rest up.", resizes: true },
    { name: "remove", signature: "remove(long) -> T", doc: "Remove and return the element at an index. With a count, remove and return that many.", resizes: true },
    { name: "fill", signature: "fill(T) -> [T]", doc: "Put a value in every element, or what a function gives for each index. Returns the array.", resizes: false },
    { name: "flat", signature: "flat() -> T", doc: "Join an array of arrays into one.", resizes: false },
];

// `T` as a whole word: "[T]" but not "Tree".
def with_element(signature: str, elem: str) -> str {
    let out = "";
    for i in 0..len(signature) {
        let c = signature[i];
        let next = if i + 1 < len(signature) { signature[i + 1] } else { ' ' };
        let alone = !(next >= 'a' && next <= 'z') && !(next >= 'A' && next <= 'Z');
        out += if c == 'T' && alone { elem } else { chr(c) }
    }
    out
}

def element_of(t: Type) -> Type? {
    if t.k == K.tarr { return some((t as TOf).of) }
    if t.k == K.tarrfix { return some((t as TFix).of) }
    none
}

/** The members of an array type, with its own element type in each signature. */
def array_members(t: Type) -> [ArrayHelp] {
    let out: [ArrayHelp] = [];
    if t.k == K.tview {
        let v = t as TFix;
        let elem = tstr(v.of);
        out += view_help(elem);
        if v.n == 2 {
            out += { name: "at", signature: "at(row: long, col: long, pad: " + elem + ") -> " + elem, doc: "Return the pad value outside the view, including empty axes.", resizes: false };
            out += { name: "clamped", signature: "clamped(row: long, col: long) -> " + elem, doc: "Clamp each index to a nonempty axis.", resizes: false };
        }
    }
    if let some(elem) = element_of(t) {
        out += view_help(tstr(elem));
        for entry in ARRAY_HELP {
            if entry.resizes && t.k == K.tarrfix { continue }
            if entry.name == "flat" && element_of(elem) == none { continue }
            out += { ...entry, signature: with_element(entry.signature, tstr(elem)) }
        }
    }
    out
}

def view_help(elem: str) -> ArrayHelp {
    { name: "view", signature: "view(shape: [long; N]) -> Result<View[" + elem + "; N], ShapeError>",
      doc: "Alias these elements in C order. Rank is static; one extent may be -1.", resizes: false }
}

// Methods checked directly rather than resolved to a user declaration.
def intrinsic_members(t: Type) -> [ArrayHelp] {
    if t.k == K.twork {
        let out: [ArrayHelp] = [];
        for key in ["global", "local", "group", "size"] {
            for axis in ["x", "y", "z"] {
                let name = key + "_" + axis;
                let what = key == "size" ? "workgroup size" : key + " coordinate";
                out += { name, signature: name + "() -> long", doc: "The " + what + " on the " + axis + " axis.", resizes: false };
            }
        }
        for elem in ["f32", "i32", "u32"] {
            let name = "shared_" + elem;
            out += { name, signature: name + "(count: long) -> [" + elem + "]", doc: "Group-local storage with a constant element count.", resizes: false };
        }
        out += { name: "barrier", signature: "barrier() -> void", doc: "Synchronize every lane of this group, including edge lanes.", resizes: false };
        return out
    }
    if t.k == K.tunion {
        let parts = types.try_parts(t);
        if parts.err.k != K.tnone {
            let arg = parts.ok.k == K.tvoid ? "" : tstr(parts.ok);
            let signature = "fold((" + arg + ") -> U, (" + tstr(parts.err_payload) + ") -> U) -> U";
            return [{ name: "fold", signature, doc: "Call exactly one of the success and error handlers.", resizes: false }]
        }
    }
    array_members(t)
}

def intrinsic_member(t: Type, name: str) -> ArrayHelp? { intrinsic_members(t).find(m => m.name == name) }

export { ArrayHelp, array_members, intrinsic_members, intrinsic_member };
