import std.scene;
import std.spatial as s;
import std.color;
import std.math;
import std.struct;

// glTF factors and vertex colors are linear; scene stores packed display RGB.
def channel(linear: float) -> long {
    let v = linear <= 0.0031308 ? 12.92 * linear : 1.055 * math.pow(linear, 1 / 2.4) - 0.055;
    (v * 255 + 0.5) as long
}

def factor(o: Object, key: str) -> Result<float, Error> {
    let some(v) = o[key] else { return 1.0 }
    let some(f) = v.as_float() else { fail invalid("invalid " + key) }
    if f < 0 || f > 1 { fail invalid(key + " out of range") }
    f
}

def read_material(o: Object) -> Result<scene.Material, Error> {
    try reject(o, ["normalTexture", "occlusionTexture", "emissiveTexture"])
    if (try text(o, "alphaMode", "OPAQUE")) != "OPAQUE" { fail unsupported("nonopaque material") }
    let pbr = try members(o, "pbrMetallicRoughness")
    try reject(pbr, ["baseColorTexture", "metallicRoughnessTexture"])
    let base = [1.0, 1.0, 1.0, 1.0]
    if "baseColorFactor" in pbr { base = try numbers(pbr, "baseColorFactor", 4) }
    for v in base { if v < 0 || v > 1 { fail invalid("baseColorFactor out of range") } }
    let rgb = color.rgb(channel(base[0]), channel(base[1]), channel(base[2]))
    // Scene emission multiplies the base color, not an independent tint.
    let emission = 0.0
    if "emissiveFactor" in o {
        let glow = try numbers(o, "emissiveFactor", 3)
        let peak = max(base[0], max(base[1], base[2]))
        if peak > 0 { emission = max(glow[0], max(glow[1], glow[2])) / peak }
        if !math.is_finite((emission as f32) as float) { fail unsupported("emission out of range") }
        for i in 0..3 {
            if glow[i] < 0 || glow[i] > 1 { fail invalid("emissiveFactor out of range") }
            if abs(glow[i] - base[i] * emission) > 1e-7 { fail unsupported("independent emissive color") }
        }
    }
    new scene.Material(color: rgb, roughness: try factor(pbr, "roughnessFactor"),
        metallic: try factor(pbr, "metallicFactor"), emission: emission)
}

// Accessor validation guarantees every read fits the bufferView. Reinterpret
// only an aligned local integer, never a pointer into untrusted byte storage.
def as_f32(bits: u32) -> f32 {
    let p: *f32 = ptr_from(ptr_addr(&bits));
    *p
}

def (a: Accessor) component(i: long, lane: long) -> float {
    let offset = a.start + i * a.stride + lane * a.width
    if a.width == 1 { return (a.data[offset] as float) / 255 }
    if a.width == 2 { return (struct.get_u16le(a.data, offset) as float) / 65535 }
    as_f32(struct.get_u32le(a.data, offset) as u32) as float
}

def (a: Accessor) triple(i: long) -> s.Vec3 {
    s.vec3(a.component(i, 0), a.component(i, 1), a.component(i, 2))
}

def attribute(attrs: Object, name: str, accessors: [Accessor]) -> Result<Accessor, Error> {
    let a = accessors[try reference(attrs, name, len(accessors))]
    if a.target == 34963 || a.stride % 4 != 0 || a.start % 4 != 0 || a.offset % 4 != 0 {
        fail invalid("invalid vertex layout: " + name)
    }
    // Only unsigned bytes and shorts can be normalized by read_accessor.
    let float_or_normalized = a.kind == 5126 || a.normalized
    if name == "COLOR_0" {
        if !float_or_normalized || (a.lanes != 3 && a.lanes != 4) { fail invalid("invalid COLOR_0 format") }
    } else if name == "TEXCOORD_0" {
        if !float_or_normalized || a.lanes != 2 { fail unsupported("unsupported attribute format: " + name) }
    } else if a.kind != 5126 || a.lanes != 3 { fail unsupported("unsupported attribute format: " + name) }
    a
}

def optional_attribute(attrs: Object, name: str, accessors: [Accessor], count: long) -> Result<Accessor?, Error> {
    if !(name in attrs) { return none }
    let a = try attribute(attrs, name, accessors)
    if a.count != count { fail invalid(name + " count mismatch") }
    some(a)
}

def read_colors(a: Accessor) -> Result<[color.Color], Error> {
    let colors: [color.Color] = []
    for i in 0..a.count {
        let c = a.triple(i)
        let alpha = a.lanes == 4 ? a.component(i, 3) : 1.0
        if !(c.x >= 0 && c.x <= 1 && c.y >= 0 && c.y <= 1 && c.z >= 0 && c.z <= 1 && alpha >= 0 && alpha <= 1) {
            fail invalid("COLOR_0 component out of range")
        }
        colors += color.rgba(channel(c.x), channel(c.y), channel(c.z), (alpha * 255 + 0.5) as long)
    }
    colors
}

def write_vertex(out: [f32], p: s.Vec3, n: s.Vec3, tex: Accessor?, i: long) -> void {
    out += p.x as f32
    out += p.y as f32
    out += p.z as f32
    out += n.x as f32
    out += n.y as f32
    out += n.z as f32
    // glTF origin is top left, scene geometry uses bottom left.
    if let some(uv) = tex {
        out += uv.component(i, 0) as f32
        out += (1 - uv.component(i, 1)) as f32
    } else { out += 0f; out += 0f }
}

type MeshBudget = { vertices: long, indices: long, primitives: long }

def read_indices(o: Object, accessors: [Accessor], positions: long, budget: MeshBudget) -> Result<[long], Error> {
    let count = positions
    let index: Accessor? = none
    if "indices" in o {
        let a = accessors[try reference(o, "indices", len(accessors))]
        if a.lanes != 1 || a.kind == 5126 || a.normalized || a.target == 34962 || a.interleaved {
            fail invalid("expected tightly packed unsigned indices")
        }
        count = a.count
        index = some(a)
    }
    if count % 3 != 0 { fail invalid("incomplete triangle list") }
    budget.indices += count
    if budget.indices > 6000000 { fail limit("index budget exceeded") }
    let result: [long] = []
    if let some(a) = index {
        for i in 0..count {
            let start = a.start + i * a.stride
            let n = match a.width {
                1 => struct.get_u8(a.data, start),
                2 => struct.get_u16le(a.data, start),
                _ => struct.get_u32le(a.data, start)
            }
            if n >= positions || n == (1 << (a.width * 8)) - 1 { fail invalid("vertex index out of bounds or reserved") }
            result += n
        }
    } else {
        for i in 0..count { result += i }
    }
    result
}

def primitive(o: Object, accessors: [Accessor], budget: MeshBudget) -> Result<scene.Geometry, Error> {
    if (try integer(o, "mode", 4)) != 4 { fail unsupported("expected TRIANGLES primitive") }
    if "targets" in o { fail unsupported("morph targets") }
    let attrs = try members(o, "attributes")
    for name in attrs {
        if !(name in ["POSITION", "NORMAL", "TEXCOORD_0", "COLOR_0"]) { fail unsupported("vertex attribute: " + name) }
    }
    let p = try attribute(attrs, "POSITION", accessors)
    let normal = try optional_attribute(attrs, "NORMAL", accessors, p.count)
    let tex = try optional_attribute(attrs, "TEXCOORD_0", accessors, p.count)
    let tint = try optional_attribute(attrs, "COLOR_0", accessors, p.count)
    let indices = try read_indices(o, accessors, p.count, budget)
    // Bound the source colors too, including unused vertices of indexed meshes.
    let count = normal != none ? p.count : len(indices)
    budget.vertices += tint != none ? max(count, p.count) : count
    if budget.vertices > 2000000 { fail limit("expanded vertex budget exceeded") }
    let colors: [color.Color] = []
    if let some(a) = tint {
        let source = try read_colors(a)
        // Expand in the original index order before flat normals rewrite it.
        if normal == none && "indices" in o {
            for i in indices { colors += source[i] }
        } else { colors = source }
    }
    let vertices: [f32] = []
    if let some(n) = normal {
        for i in 0..p.count { write_vertex(vertices, p.triple(i), n.triple(i), tex, i) }
    } else {
        // A vertex shared by two faces may need two different flat normals.
        for face in 0..len(indices) / 3 {
            let i = face * 3
            let a = p.triple(indices[i])
            let b = p.triple(indices[i + 1])
            let c = p.triple(indices[i + 2])
            let n = (b - a).cross(c - a).unit()
            write_vertex(vertices, a, n, tex, indices[i])
            write_vertex(vertices, b, n, tex, indices[i + 1])
            write_vertex(vertices, c, n, tex, indices[i + 2])
            for j in i..i + 3 { indices[j] = j }
        }
    }
    try scene.triangles(vertices, indices, colors) catch e => { fail invalid(e.message) }
}

def read_meshes(root: Object, accessors: [Accessor], materials: [scene.Material]) -> Result<[[scene.Mesh]], Error> {
    let result: [[scene.Mesh]] = []
    let budget: MeshBudget = { vertices: 0, indices: 0, primitives: 0 }
    let fallback = new scene.Material(roughness: 1, metallic: 1)
    for item in try array(root, "meshes") {
        let mesh = try object(item, "mesh")
        if "weights" in mesh { fail unsupported("morph weights") }
        let parts: [scene.Mesh] = []
        for entry in try array(mesh, "primitives") {
            budget.primitives++
            if budget.primitives > MAX_ITEMS { fail limit("too many primitives") }
            let o = try object(entry, "primitive")
            let mat = fallback
            if "material" in o { mat = materials[try reference(o, "material", len(materials))] }
            let geometry = try primitive(o, accessors, budget)
            // glTF colors multiply only the base, but scene emission is a
            // multiple of the tinted base. Do not silently recolor emitters.
            if mat.emission > 0 {
                let r = color.red(mat.color) > 0
                let g = color.green(mat.color) > 0
                let b = color.blue(mat.color) > 0
                for c in geometry.colors {
                    if r && color.red(c) != 255 || g && color.green(c) != 255 || b && color.blue(c) != 255 {
                        fail unsupported("COLOR_0 changes emissive color")
                    }
                }
            }
            parts += { geometry, material: mat, tint: 0xffffffff }
        }
        if !len(parts) { fail invalid("mesh without primitives") }
        result += parts
    }
    result
}
