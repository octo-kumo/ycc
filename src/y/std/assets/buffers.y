import std.fs;
import std.path;
import std.struct;

// No URI decoding or path normalization: accept only literal local .bin
// components. In particular, never reinterpret backslashes or % escapes.
def safe_uri(uri: str) -> bool {
    if !uri.ends_with(".bin") || len(uri) > 1024 { return false }
    for part in uri.split("/") {
        if !part || part.starts_with(".") || part.ends_with(".") { return false }
        for c in part {
            if c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' || c >= '0' && c <= '9' { continue }
            if c != '_' && c != '-' && c != '.' { return false }
        }
    }
    true
}

def external(base: str?, uri: str, size: long) -> Result<[byte], Error> {
    if !safe_uri(uri) { fail unsupported("unsafe or unsupported buffer URI") }
    if !base { fail unsupported("external buffers require load(path)") }
    if target.os != "linux" { fail unsupported("external buffers require Linux") }
    // open_path pins an O_PATH descriptor with RESOLVE_NO_SYMLINKS. Reopen
    // that exact regular file rather than resolving the untrusted path twice.
    let pinned = try fs.open_path(path.join(base!, uri)) catch e => { fail file_error(uri, e) }
    defer pinned.close()
    let descriptor = f"/proc/self/fd/{pinned.fd}"
    if !fs.is_file(descriptor) { fail invalid("expected regular buffer file: " + uri) }
    let data = try fs.read(descriptor, size) catch e => { fail file_error(uri, e) }
    if len(data) != size { fail invalid("external buffer length mismatch") }
    data
}

def embedded(uri: str, size: long) -> Result<[byte], Error> {
    let comma = uri.index_of(",")
    if comma < 0 || !(uri[:comma] in ["data:application/octet-stream;base64", "data:application/gltf-buffer;base64"]) {
        fail unsupported("expected base64 glTF buffer URI")
    }
    let encoded = uri[comma + 1:]
    if len(encoded) != (size + 2) / 3 * 4 { fail invalid("base64 buffer length mismatch") }
    // struct.b64_decode tolerates non-alphabet bytes. The exact length and
    // canonical last quartet rule out skipped bytes and malformed padding.
    let data = struct.b64_decode(encoded)
    if len(data) != size || struct.b64_encode(data[(size - 1) / 3 * 3:]) != encoded[len(encoded) - 4:] {
        fail invalid("invalid base64 buffer")
    }
    data
}

def read_buffers(doc: Document, base: str?) -> Result<[[byte]], Error> {
    let entries = try array(doc.root, "buffers")
    if len(entries) > 128 { fail limit("too many buffers") }
    let result: [[byte]] = []
    let total = 0
    for v in entries {
        let buffer = try object(v, "buffer")
        let size = try integer(buffer, "byteLength")
        if size < 1 { fail invalid("missing or invalid buffer length") }
        total += size
        if total > MAX_FILE { fail limit("buffer budget exceeded") }
        if !len(result) && doc.binary != none {
            if "uri" in buffer { fail invalid("GLB BIN buffer must not have a URI") }
            let data = doc.binary!
            if len(data) < size || len(data) > size + 3 { fail invalid("GLB BIN length mismatch") }
            for i in size..len(data) { if data[i] != 0 { fail invalid("invalid GLB BIN padding") } }
            result += data[:size]
        } else {
            let uri = try text(buffer, "uri")
            if !uri { fail invalid("missing buffer URI or GLB BIN chunk") }
            if uri.starts_with("data:") { result += try embedded(uri, size) }
            else { result += try external(base, uri, size) }
        }
    }
    if !len(result) && doc.binary != none { fail invalid("missing GLB buffer description") }
    result
}

type BufferView = { data: [byte], start: long, size: long, stride: long, target: long }
type Accessor = {
    data: [byte], start: long, stride: long, count: long, kind: long, width: long,
    lanes: long, normalized: bool, target: long, interleaved: bool, offset: long
}

def read_view(o: Object, buffers: [[byte]]) -> Result<BufferView, Error> {
    let data = buffers[try reference(o, "buffer", len(buffers))]
    let start = try integer(o, "byteOffset", 0)
    let size = try integer(o, "byteLength")
    let stride = try integer(o, "byteStride", 0)
    let target = try integer(o, "target", 0)
    if size < 1 || start + size > len(data) { fail invalid("bufferView out of bounds") }
    if "byteStride" in o && (stride < 4 || stride > 252 || stride % 4 != 0) { fail invalid("invalid byteStride") }
    if "target" in o && target != 34962 && target != 34963 { fail invalid("invalid bufferView target") }
    { data, start, size, stride, target }
}

def read_accessor(o: Object, views: [BufferView]) -> Result<Accessor, Error> {
    if "sparse" in o { fail unsupported("sparse accessor") }
    let view = views[try reference(o, "bufferView", len(views))]
    let offset = try integer(o, "byteOffset", 0)
    let count = try integer(o, "count")
    let kind = try integer(o, "componentType")
    let shape = try text(o, "type")
    let normalized = try boolean(o, "normalized")
    let lanes = match shape { "SCALAR" => 1, "VEC2" => 2, "VEC3" => 3, "VEC4" => 4, _ => 0 }
    let width = match kind { 5121 => 1, 5123 => 2, 5125 | 5126 => 4, _ => 0 }
    if !lanes || !width { fail unsupported(f"accessor format {shape}, componentType {kind}") }
    if normalized && width == 4 { fail invalid("invalid normalized accessor") }
    let stride = view.stride || width * lanes
    let start = view.start + offset
    if start % width != 0 || offset % width != 0 || stride < width * lanes { fail invalid("accessor alignment or stride") }
    if count < 1 || offset + stride * (count - 1) + width * lanes > view.size {
        fail invalid("accessor out of bounds")
    }
    { data: view.data, start, stride, count, kind, width, lanes, normalized,
        target: view.target, interleaved: view.stride != 0, offset }
}

def read_accessors(doc: Document, base: str?) -> Result<[Accessor], Error> {
    let buffers = try read_buffers(doc, base)
    let views: [BufferView] = []
    for v in try array(doc.root, "bufferViews") { views += try read_view(try object(v, "bufferView"), buffers) }
    let accessors: [Accessor] = []
    for v in try array(doc.root, "accessors") { accessors += try read_accessor(try object(v, "accessor"), views) }
    accessors
}
