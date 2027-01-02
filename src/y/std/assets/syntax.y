import std.json;
import std.io;
import std.struct;

/** `io` for unreadable files, `invalid` for malformed data, `unsupported`
for features outside the static subset, `limit` for resource limits. */
type Error = { code: str, message: str }

def invalid(message: str) -> Error { { code: "invalid", message } }
def unsupported(message: str) -> Error { { code: "unsupported", message } }
def limit(message: str) -> Error { { code: "limit", message } }
def file_error(path: str, e: io.Error) -> Error {
    if e.code == io.LIMIT { return limit("file too large: " + path) }
    { code: "io", message: f"{e.operation} {path}: {e.code}" }
}

// Bound source storage separately from geometry expansion and placements.
const MAX_FILE = 67108864
const MAX_JSON = 8388608
const MAX_ITEMS = 65536

type Object = { str => json.Val }
type Document = { root: Object, binary: [byte]? }

// Missing optional members take their defaults; null and wrong types never do.
def object(value: json.Val, key: str) -> Result<Object, Error> {
    let some(o) = value.as_obj() else { fail invalid(key + " must be an object") }
    if "extensions" in o { fail unsupported("extensions on " + key) }
    o
}

def members(o: Object, key: str) -> Result<Object, Error> {
    if let some(v) = o[key] { return try object(v, key) }
    json.obj()
}

def array(o: Object, key: str) -> Result<[json.Val], Error> {
    let some(v) = o[key] else { return json.arr() }
    let some(a) = v.as_arr() else { fail invalid(key + " must be an array") }
    if len(a) > MAX_ITEMS { fail limit("too many " + key) }
    a
}

def text(o: Object, key: str, fallback = "") -> Result<str, Error> {
    let some(v) = o[key] else { return fallback }
    let some(t) = v.as_str() else { fail invalid(key + " must be a string") }
    t
}

def boolean(o: Object, key: str) -> Result<bool, Error> {
    let some(v) = o[key] else { return false }
    let some(b) = v.as_bool() else { fail invalid(key + " must be a boolean") }
    b
}

// All glTF offsets, counts and indices must fit in a u32. Products of a
// count and the maximum 252-byte stride then fit comfortably in a long.
def unsigned(v: json.Val, key: str) -> Result<long, Error> {
    let some(n) = v.as_long() else { fail invalid(key + " must be an integer") }
    if n < 0 || n > 0xffffffff { fail invalid(key + " out of range") }
    n
}

def integer(o: Object, key: str, fallback = -1) -> Result<long, Error> {
    if let some(v) = o[key] { return try unsigned(v, key) }
    fallback
}

def reference(o: Object, key: str, count: long) -> Result<long, Error> {
    let i = try integer(o, key)
    if i < 0 || i >= count { fail invalid("missing or invalid " + key + " index") }
    i
}

def numbers(o: Object, key: str, count: long) -> Result<[float], Error> {
    let values = try array(o, key)
    if len(values) != count { fail invalid(f"{key} requires {count} numbers") }
    let out: [float] = []
    for v in values {
        let some(n) = v.as_float() else { fail invalid("invalid number in " + key) }
        out += n
    }
    out
}

def reject(o: Object, keys: [str]) -> Result<void, Error> {
    for key in keys { if key in o { fail unsupported("unsupported glTF field: " + key) } }
}

// GLB chunks are little-endian, four-byte aligned, JSON first and BIN second.
def document(bytes: [byte]) -> Result<Document, Error> {
    if len(bytes) > MAX_FILE { fail limit("model too large") }
    let start = 0
    let end = len(bytes)
    let binary: [byte]? = none
    if len(bytes) >= 4 && struct.get_u32le(bytes, 0) == 0x46546c67 {
        if len(bytes) < 20 || struct.get_u32le(bytes, 8) != len(bytes) || len(bytes) % 4 != 0 {
            fail invalid("invalid GLB length")
        }
        if struct.get_u32le(bytes, 4) != 2 { fail unsupported("expected GLB version 2") }
        start = 20
        end = start + struct.get_u32le(bytes, 12)
        if struct.get_u32le(bytes, 16) != 0x4e4f534a || end > len(bytes) || end % 4 != 0 {
            fail invalid("invalid GLB JSON chunk")
        }
        if end != len(bytes) {
            if len(bytes) - end < 8 || struct.get_u32le(bytes, end) != len(bytes) - end - 8 {
                fail invalid("invalid GLB BIN length")
            }
            if struct.get_u32le(bytes, end + 4) != 0x004e4942 { fail unsupported("expected GLB BIN chunk") }
            binary = some(bytes[end + 8:])
        }
    }
    if end - start > MAX_JSON { fail limit("glTF JSON too large") }
    let tree = try json.parse(from_bytes(bytes[start:end])) catch e => {
        fail invalid(f"JSON at byte {e.start}: {e.message}")
    }
    let root = try object(tree, "glTF")
    let asset = try members(root, "asset")
    if !("version" in asset) { fail invalid("missing asset.version") }
    if (try text(asset, "version")) != "2.0" || (try text(asset, "minVersion", "2.0")) != "2.0" {
        fail unsupported("expected glTF 2.0")
    }
    for v in try array(root, "extensionsRequired") {
        let some(name) = v.as_str() else { fail invalid("invalid required extension") }
        fail unsupported("required extension: " + name)
    }
    try reject(root, ["skins", "animations", "textures", "images", "cameras"])
    { root, binary }
}
