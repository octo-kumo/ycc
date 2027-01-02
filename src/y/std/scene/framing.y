import std.math;
import std.spatial as s;

type Extents = value { lo: s.Vec3, hi: s.Vec3 }

def below(node: Node, parent: Node) -> bool {
    while node != parent {
        if !node.parent { return false }
        node = node.parent!
    }
    true
}

def local_bounds(m: MeshNode) -> Extents {
    if let some(b) = m.batch {
        let wind = s.vec3(2, 2, 2) * b.sway
        return { lo: b.lower - wind, hi: b.upper + wind }
    }
    { lo: m.mesh.geometry.lower, hi: m.mesh.geometry.upper }
}

def corner(bounds: Extents, i: long) -> s.Vec3 {
    s.vec3((i & 1) == 0 ? bounds.lo.x : bounds.hi.x, (i & 2) == 0 ? bounds.lo.y : bounds.hi.y,
        (i & 4) == 0 ? bounds.lo.z : bounds.hi.z)
}

/** Frame the active meshes of a world or subtree, preserving the view
rotation. Returns the world-space orbit target. An empty or point subject
uses a unit box. A camera cannot frame geometry attached to itself. */
def (camera: CameraNode) fit(subject?: Node, aspect = 1.0, padding = 1.1) -> Result<s.Vec3, Error> {
    if !(aspect > 0 && padding >= 1 && math.is_finite(aspect) && math.is_finite(padding)) {
        fail err("size", "expected positive aspect and padding >= 1")
    }
    let l = try lens(camera, 1, 1)
    let anchor = s.vec3(0, 0, 0)
    let w = camera.node.world
    if let some(root) = subject {
        if !root.alive || root.world != w { fail err("world", "expected a live subject in this camera's world") }
        anchor = root.world_position
    }
    let inverse = l.rotation.inverse()
    let low = s.vec3(0, 0, 0)
    let high = low
    let empty = true
    for mesh in w.meshes {
        if !mesh.node.active() || (subject != none && !below(mesh.node, subject!)) { continue }
        if let some(b) = mesh.batch { if !b.count() { continue } }
        if below(mesh.node, camera.node) { fail err("cycle", "cannot frame a camera's own child") }
        if empty { anchor = mesh.node.world_position }
        let model = mesh.node.matrix().relative(anchor)
        let bounds = local_bounds(mesh)
        for i in 0..8 {
            let p = inverse.rotate(model.point(corner(bounds, i)))
            low = empty ? p : s.vec3(min(low.x, p.x), min(low.y, p.y), min(low.z, p.z))
            high = empty ? p : s.vec3(max(high.x, p.x), max(high.y, p.y), max(high.z, p.z))
            empty = false
        }
    }
    let center = anchor + l.rotation.rotate((low + high) * 0.5)
    let half = high == low ? s.vec3(0.5, 0.5, 0.5) : (high - low) * 0.5
    let reach = max(half.y, half.x / aspect) * padding * l.projection.c1.y
    let distance = half.z + max(l.near * 1.001, reach)
    if !(distance + half.z <= l.far) { fail err("depth", "subject exceeds the camera depth range") }
    try camera.node.move_to(center + l.rotation.rotate(s.vec3(0, 0, distance)))
    center
}
