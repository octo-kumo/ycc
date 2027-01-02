import std.assets;
import std.scene;
import std.json;
import std.struct;

// Three interleaved vertices. Keep the same stride for all component types;
// the fourth color lane doubles as nonzero padding for RGB accessors.
def payload(kind: long) -> [byte] {
    let data: [byte] = []
    let one = 0x3f800000
    for row in [[0, 0, 2, 1, 0, 1], [1, 0, 0, 2, 1, 0], [0, 1, 1, 0, 2, 2]] {
        data += struct.u32le(row[0] * one) + struct.u32le(row[1] * one) + struct.zeros(12) + struct.u32le(one)
        for i in 2..6 {
            let v = row[i]
            if kind == 5121 { data += struct.u8([0, 128, 255][v]) }
            else if kind == 5123 { data += struct.u16le([0, 32768, 65535][v]) }
            else { data += struct.u32le([0, 0x3f000000, one][v]) }
        }
        data += struct.zeros((40 - len(data) % 40) % 40)
    }
    data += b"\x01\x02\x00\x00\x02\x01\x00\x00"
    data
}

def model(kind: long, shape: str) -> json.Val {
    json{
        asset: { version: "2.0" }, nodes: [{ mesh: 0 }],
        buffers: [{ byteLength: 128 }],
        bufferViews: [{ buffer: 0, byteLength: 120, byteStride: 40 }, { buffer: 0, byteOffset: 120, byteLength: 6 }],
        accessors: [
            { bufferView: 0, componentType: 5126, type: "VEC3", count: 3, min: [0, 0, 0], max: [1, 1, 0] },
            { bufferView: 0, componentType: 5126, type: "VEC3", count: 3, byteOffset: 12 },
            { bufferView: 0, componentType: (kind), type: (shape), count: 3, byteOffset: 24, normalized: (kind != 5126) },
            { bufferView: 1, componentType: 5121, type: "SCALAR", count: 6 }
        ],
        materials: [{ pbrMetallicRoughness: { baseColorFactor: [0.5, 1, 0, 1] } }],
        meshes: [{ primitives: [
            { attributes: { POSITION: 0, NORMAL: 1, COLOR_0: 2 }, indices: 3, material: 0 },
            { attributes: { POSITION: 0, COLOR_0: 2 }, indices: 3 },
            { attributes: { POSITION: 0, COLOR_0: 2 } },
            { attributes: { POSITION: 0 } }
            ] }]
    }
}

def gltf(doc: json.Val, data: [byte]) -> str {
    let buffers = doc.get_arr("buffers")!
    let buffer = buffers[0].as_obj()!
    buffer["uri"] = json.str("data:application/octet-stream;base64," + struct.b64_encode(data))
    json.stringify(doc)
}

def glb(doc: json.Val, data: [byte]) -> [byte] {
    let text = json.stringify(doc).bytes()
    text += struct.fill((4 - len(text) % 4) % 4, 32)
    let header = b"glTF" + struct.u32le(2) + struct.u32le(28 + len(text) + len(data))
    header + struct.u32le(len(text)) + b"JSON" + text + struct.u32le(len(data)) + b"BIN\x00" + data
}

def verify(m: scene.Model, rgba: bool) -> void {
    // Half linear intensity is 188 in display RGB, but 128 in straight alpha.
    let a = rgba ? 0x80ffbc00 : 0xffffbc00
    let b = rgba ? 0x0000ffbc : 0xff00ffbc
    let c = 0xffbc00ff
    let meshes = m.parts[0].meshes
    assert meshes[0].material.color == 0xffbcff00 && !meshes[0].material.transparent
    assert meshes[0].geometry.colors == [a, b, c] && meshes[0].geometry.indices == [1, 2, 0, 0, 2, 1]
    assert meshes[1].geometry.colors == [b, c, a, a, c, b] && meshes[1].geometry.indices == [0, 1, 2, 3, 4, 5]
    assert meshes[2].geometry.colors == [a, b, c] && !len(meshes[3].geometry.colors)
}

def reject(bytes: [byte], code = "invalid") -> void {
    if let { error: e } = assets.decode(bytes) { assert e.code == code && e.message != "", e.message }
    else { assert false, "unexpected color decode success" }
}

def exercise() -> Result<void, assets.Error> {
    for kind in [5121, 5123, 5126] {
        let data = payload(kind)
        for shape in ["VEC3", "VEC4"] {
            let doc = model(kind, shape)
            verify(try assets.decode(glb(doc, data)), shape == "VEC4")
            verify(try assets.decode(gltf(doc, data).bytes()), shape == "VEC4")
        }
        let doc = model(kind, "VEC4")
        let accessors = doc.get_arr("accessors")!
        let attr = accessors[2].as_obj()!
        attr["normalized"] = json.boolean(kind == 5126)
        reject(glb(doc, data))
    }
    let data = payload(5126)
    let doc = model(5126, "VEC4")
    for bits in [0xbf800000, 0x3f800001, 0x7f800000, 0x7fc00000] {
        for offset in [24, 116] {
            let bad = data[:]
            bad[offset:offset + 4] = struct.u32le(bits)
            reject(glb(doc, bad))
        }
    }
    let accessors = doc.get_arr("accessors")!
    let attr = accessors[2].as_obj()!
    attr["count"] = json.num(2)
    reject(glb(doc, data))
    attr["count"] = json.num(3)
    attr["componentType"] = json.num(5125)
    reject(glb(doc, data))
    for shape in ["SCALAR", "VEC2"] { reject(glb(model(5126, shape), data)) }
    // Even when the absolute address is aligned, the attribute's offset
    // within its view must also be a multiple of four.
    let misaligned = model(5121, "VEC4")
    let views = misaligned.get_arr("bufferViews")!
    views += json{ buffer: 0, byteOffset: 1, byteLength: 119, byteStride: 40 }
    let inputs = misaligned.get_arr("accessors")!
    let tint = inputs[2].as_obj()!
    tint["bufferView"] = json.num(2)
    tint["byteOffset"] = json.num(23)
    reject(glb(misaligned, payload(5121)))
    let text = gltf(model(5121, "VEC4"), payload(5121))
    reject(text.replace("\"COLOR_0\":2", "\"COLOR_0\":2,\"COLOR_1\":2").bytes(), "unsupported")
    reject(text.replace("COLOR_0", "COLOR_2").bytes(), "unsupported")
    reject(text.replace("\"pbrMetallicRoughness\":", "\"emissiveFactor\":[0.5,1,0],\"pbrMetallicRoughness\":").bytes(), "unsupported")
    reject(text.replace("\"COLOR_0\":2", "\"COLOR_0\":99").bytes())
    reject(text.replace("\"byteOffset\":24", "\"byteOffset\":25").bytes())
    println("static asset colors ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
