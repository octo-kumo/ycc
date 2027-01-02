// scratch
import std.assets;
import std.scene;
import std.spatial as s;
import std.json;
import std.struct;
import std.fs;

// Two perpendicular triangles share an edge. Positions and authored normals
// are f32; UVs use normalized unsigned shorts in the same interleaved view.
def payload() -> [byte] {
    let data: [byte] = []
    for row in [[0, 0, 0, 0, 0, 1, 0, 0], [1, 0, 0, 0, 0, 1, 1, 0], [0, 1, 0, 0, 0, 1, 0, 1], [0, 0, 1, 1, 0, 0, 1, 1]] {
        for i in 0..6 { data += struct.u32le(row[i] * 0x3f800000) }
        for i in 6..8 { data += struct.u16le(row[i] * 65535) }
    }
    data += b"\x00\x01\x02\x00\x02\x03"
    data
}

def model_json(uri = "") -> str {
    let doc = json{
        asset: { version: "2.0" }, scene: 0, scenes: [{ nodes: [1] }],
        nodes: [
            { name: "Panel", mesh: 0, translation: [0, 2, 0], rotation: [0, 0, 1, 0] },
            { name: "Root", children: [0, 2], matrix: [1, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1, 0, 5, 0, 0, 1] },
            { name: "Twin", mesh: 0 }
        ],
        buffers: [{ byteLength: 118 }],
        bufferViews: [{ buffer: 0, byteLength: 112, byteStride: 28 }, { buffer: 0, byteOffset: 112, byteLength: 6 }],
        accessors: [
            { bufferView: 0, count: 4, componentType: 5126, type: "VEC3", min: [0, 0, 0], max: [1, 1, 1] },
            { bufferView: 0, count: 4, componentType: 5126, type: "VEC3", byteOffset: 12 },
            { bufferView: 0, count: 4, componentType: 5123, type: "VEC2", byteOffset: 24, normalized: true },
            { bufferView: 1, count: 6, componentType: 5121, type: "SCALAR" },
            { bufferView: 0, count: 3, componentType: 5126, type: "VEC3", min: [0, 0, 0], max: [1, 1, 0] }
        ],
        materials: [{ pbrMetallicRoughness: { baseColorFactor: [1, 0.5, 0, 1], metallicFactor: 0.25, roughnessFactor: 0.75 }, emissiveFactor: [0.5, 0.25, 0] }],
        meshes: [{ primitives: [
            { attributes: { POSITION: 0, NORMAL: 1, TEXCOORD_0: 2 }, indices: 3, material: 0 },
            { attributes: { POSITION: 0 }, indices: 3 },
            { attributes: { POSITION: 4 } }
            ] }]
    }
    if uri {
        let buffers = doc.get_arr("buffers")!
        let buffer = buffers[0].as_obj()!
        buffer["uri"] = json.str(uri)
    }
    json.stringify(doc)
}

def glb(text: str, data: [byte]) -> [byte] {
    let source = text.bytes() + struct.fill((4 - len(text) % 4) % 4, 32)
    let binary = data + struct.zeros((4 - len(data) % 4) % 4)
    let header = b"glTF" + struct.u32le(2) + struct.u32le(28 + len(source) + len(binary))
    header + struct.u32le(len(source)) + b"JSON" + source + struct.u32le(len(binary)) + b"BIN\x00" + binary
}

def verify(model: scene.Model) -> void {
    assert len(model.parts) == 3 && model.parts[0].source == 1 && model.parts[1].parent == 0
    let meshes = model.parts[1].meshes
    assert len(meshes) == 3 && model.parts[2].meshes[0] == meshes[0]
    let mat = model.materials[0]
    assert meshes[0].material == mat && mat.color == 0xffffbc00 && mat.emission == 0.5
    assert mat.metallic == 0.25 && mat.roughness == 0.75
    assert meshes[1].material.metallic == 1 && meshes[1].material.roughness == 1
    let smooth = meshes[0].geometry
    assert len(smooth.vertices) == 32 && smooth.indices == [0, 1, 2, 0, 2, 3]
    assert smooth.vertices[27] == 1f && smooth.vertices[29] == 0f
    let ray: scene.Ray = { origin: s.vec3(0.25, 0.25, 1), direction: s.vec3(0, 0, -1) }
    assert smooth.intersect(ray)!.uv == s.vec2(0.25, 0.75)
    let flat = meshes[1].geometry
    assert flat.indices == [0, 1, 2, 3, 4, 5] && flat.vertices[5] == 1f && flat.vertices[27] == 1f
    assert meshes[2].geometry.indices == [0, 1, 2]
    let w = new scene.World()
    let a = w.add(model)
    let b = w.add(model)
    assert len(w.roots) == 2 && len(w.meshes) == 12 && a.node != b.node
    let p = a.find_node("Panel")!
    assert p.parent! == a.find_node("Root")! && p.world_position == s.vec3(5, 4, 0)
    assert p.matrix().direction(s.vec3(1, 0, 0)) == s.vec3(-1, 0, 0)
    assert a.meshes[0].node.parent! == p && a.meshes[0].mesh == b.meshes[0].mesh
    assert a.find_node("absent") == none
    p.position.x = 1
    a.node.position.z = 3
    assert a.meshes[0].node.world_position == s.vec3(6, 4, 3)
    assert b.find_node("Panel")!.world_position == s.vec3(5, 4, 0)
    a.meshes[0].tint = 0xff00ff00
    assert b.meshes[0].tint == 0xffffffff && a.meshes[3].tint == 0xffffffff
    a.node.remove()
    assert len(w.meshes) == 6 && b.node.alive && a.find_node("Panel") == none
}

def reject(data: [byte], code: str) -> void {
    if let { error: e } = assets.decode(data) { assert e.code == code && e.message != "", e.message }
    else { assert false, "unexpected decode success" }
}

def exercise() -> Result<void, assets.Error> {
    let data = payload()
    let text = model_json()
    let binary = glb(text, data)
    verify(try assets.decode(binary))
    reject(b"{", "invalid")
    reject(b"[]", "invalid")
    reject(glb(text.replace("\"byteLength\":118", "\"byteLength\":67108865"), data), "limit")
    reject(glb(text.replace("\"bufferView\":1", "\"bufferView\":-1"), data), "invalid")
    reject(glb(text.replace("\"byteLength\":112", "\"byteLength\":111"), data), "invalid")
    let uri = "data:application/octet-stream;base64," + struct.b64_encode(data)
    verify(try assets.decode(model_json(uri).bytes()))
    let duplicate = try assets.decode(glb(text.replace("Twin", "Panel"), data))
    let w = new scene.World()
    assert w.add(duplicate).find_node("Panel") == none
    for cut in [0, 3, 4, 11, 19, 27, len(binary) - 1] { reject(binary[:cut], "invalid") }
    let broken = binary[:]
    broken[12] = 255
    reject(broken, "invalid")
    broken = binary[:]
    broken[len(broken) - 1] = 1
    reject(broken, "invalid")
    let bad = data[:]
    bad[112] = 4
    reject(glb(text, bad), "invalid")
    bad = data[:]
    bad[0:4] = struct.u32le(0x7f800000)
    reject(glb(text, bad), "invalid")
    reject(model_json(uri[:len(uri) - 2] + "??").bytes(), "invalid")
    for pair in [["\"children\":[0,2]", "\"children\":[1]"], ["[0,2]", "[0,0]"], ["[0,2]", "[9]"],
        ["\"mesh\":0", "\"mesh\":9"], ["\"scene\":0", "\"scene\":9"], ["\"indices\":3", "\"indices\":0"],
        ["\"count\":4", "\"count\":4294967295"], ["\"byteOffset\":12", "\"byteOffset\":-1"],
        ["\"byteStride\":28", "\"byteStride\":9"], ["\"POSITION\":4", "\"POSITION\":99"],
        ["\"translation\":[0,2,0]", "\"translation\":null"], ["\"material\":0", "\"material\":1"]] {
        assert pair[0] in text
        reject(glb(text.replace(pair[0], pair[1]), data), "invalid")
    }
    reject(glb(text.replace("\"scene\":0", "\"extensionsRequired\":[\"unknown\"]"), data), "unsupported")
    reject(glb(text.replace("\"material\":0", "\"mode\":5"), data), "unsupported")
    reject(glb(text.replace("\"metallicFactor\":0.25", "\"baseColorTexture\":{}"), data), "unsupported")
    reject(glb(text.replace("[0.5,0.25,0]", "[0,0,1]"), data), "unsupported")
    let file = "mesh.gltf"
    assert fs.write("mesh.bin", data) is Ok<long>
    let external = model_json("mesh.bin")
    reject(external.bytes(), "unsupported")
    assert fs.write_text(file, external) is Ok<long>
    if target.os == "linux" { verify(try assets.load(file)) }
    for unsafe in ["../mesh.bin", "a/../mesh.bin", "%2e%2e/mesh.bin", "/mesh.bin", "https://host/mesh.bin", "a\\mesh.bin", "C:mesh.bin"] {
        assert fs.write_text(file, model_json(unsafe)) is Ok<long>
        if let { error: e } = assets.load(file) { assert e.code == "unsupported" } else { assert false }
    }
    println("static assets ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
