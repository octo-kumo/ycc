import std.scene;
import std.spatial as s;
import std.math;

// glTF and spatial both use right-handed +Y-up, column-major matrices.
def column(a: [float], i: long) -> s.Vec4 { s.vec4(a[i], a[i + 1], a[i + 2], a[i + 3]) }

def vector(o: Object, key: str, fallback: float) -> Result<s.Vec3, Error> {
    if !(key in o) { return s.vec3(fallback, fallback, fallback) }
    let a = try numbers(o, key, 3)
    s.vec3(a[0], a[1], a[2])
}

def transform(o: Object) -> Result<s.TRS, Error> {
    if "matrix" in o {
        if "translation" in o || "rotation" in o || "scale" in o { fail invalid("node mixes matrix and TRS") }
        let m = try numbers(o, "matrix", 16)
        let matrix = s.mat4(column(m, 0), column(m, 4), column(m, 8), column(m, 12))
        let some(parts) = matrix.decompose() else { fail unsupported("expected nonsingular TRS matrix") }
        return parts
    }
    let position = try vector(o, "translation", 0)
    let scale = try vector(o, "scale", 1)
    if !scale.x || !scale.y || !scale.z { fail unsupported("singular node scale") }
    let orientation = s.identity_quat()
    if "rotation" in o {
        let a = try numbers(o, "rotation", 4)
        if abs(column(a, 0).length() - 1) > 1e-5 { fail invalid("rotation must be a unit quaternion") }
        orientation = s.quat(a[3], a[0], a[1], a[2]).unit()
    }
    let local: s.TRS = { position, orientation, scale }
    local
}

type SourceNode = { name: str, parent: long, children: [long], local: s.TRS, mesh: long }

// Validate even nodes outside the selected scene. Walk parent chains with a
// depth bound before placement: scene matrix updates recurse down the tree.
def read_nodes(root: Object, mesh_count: long) -> Result<[SourceNode], Error> {
    let nodes: [SourceNode] = []
    for item in try array(root, "nodes") {
        let o = try object(item, "node")
        try reject(o, ["skin", "camera", "weights"])
        let mesh = try integer(o, "mesh")
        if mesh >= mesh_count { fail invalid("node mesh out of bounds") }
        let children: [long] = []
        for v in try array(o, "children") { children += try unsigned(v, "child") }
        nodes += { name: try text(o, "name"), parent: -1, children, local: try transform(o), mesh }
    }
    for i in 0..len(nodes) {
        for child in nodes[i].children {
            if child >= len(nodes) { fail invalid("child index out of bounds") }
            if nodes[child].parent >= 0 { fail invalid("node has multiple parents") }
            nodes[child].parent = i
        }
    }
    for i in 0..len(nodes) {
        let depth = 0
        let parent = nodes[i].parent
        while parent >= 0 {
            if parent == i { fail invalid("cycle in node hierarchy") }
            depth++
            if depth >= 128 { fail limit("node hierarchy too deep or cyclic") }
            parent = nodes[parent].parent
        }
    }
    nodes
}

def scene_roots(root: Object, nodes: [SourceNode]) -> Result<[long], Error> {
    let scenes = try array(root, "scenes")
    let selected = try integer(root, "scene", 0)
    let roots: [long] = []
    if !len(scenes) && !("scene" in root) {
        for i in 0..len(nodes) { if nodes[i].parent < 0 { roots += i } }
        return roots
    }
    if selected >= len(scenes) { fail invalid("invalid scene index") }
    for i in 0..len(scenes) {
        let o = try object(scenes[i], "scene")
        let seen: { long } = set{}
        for v in try array(o, "nodes") {
            let id = try unsigned(v, "scene node")
            if id >= len(nodes) || nodes[id].parent >= 0 || id in seen { fail invalid("invalid scene root") }
            seen.add(id)
            if selected == i { roots += id }
        }
    }
    roots
}

def import_model(bytes: [byte], base: str?) -> Result<scene.Model, Error> {
    let doc = try document(bytes)
    let materials: [scene.Material] = []
    for v in try array(doc.root, "materials") { materials += try read_material(try object(v, "material")) }
    let nodes = try read_nodes(doc.root, len(try array(doc.root, "meshes")))
    let order = try scene_roots(doc.root, nodes)
    let accessors = try read_accessors(doc, base)
    let meshes = try read_meshes(doc.root, accessors, materials)
    // Breadth first: parents precede their children regardless of source order.
    let parts: [scene.ModelPart] = []
    let indices: { long => long } = {}
    let instances = 0
    while len(parts) < len(order) {
        let source = order[len(parts)]
        let node = nodes[source]
        let parent = indices[node.parent] ?? -1
        indices[source] = len(parts)
        let primitives: [scene.Mesh] = []
        if node.mesh >= 0 { primitives = meshes[node.mesh] }
        instances += len(primitives)
        if instances > MAX_ITEMS { fail limit("too many mesh instances") }
        parts += { source, name: node.name, parent, local: node.local, meshes: primitives }
        order += node.children
    }
    if !instances { fail invalid("no triangle meshes in selected scene") }
    { parts, materials }
}
