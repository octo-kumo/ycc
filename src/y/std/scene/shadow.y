import std.spatial as s;
import std.math;

// Two planes project along the sun onto a drifting cloud field. Reduce
// phase in double precision, before passing eye-relative axes to the GPU.
def cloud_planes(data: [f32], slot: long, w: World, eye: s.Vec3, rotation: s.Quat) -> void {
    let sun = w.sun.unit()
    let slope = sun * (1 / max(sun.y, 0.18))
    let x = s.vec3(1, -slope.x, 0) * (1 / w.cloud_scale)
    let z = s.vec3(0, -slope.z, 1) * (1 / w.cloud_scale)
    let relative = eye - s.vec3(0, w.cloud_height, 0)
    let ox = x.dot(relative)
    let oz = z.dot(relative)
    let u = ox + w.time * 0.031 + 4.25
    let v = oz + w.time * 0.009 + 7.72
    light_vector(data, slot, rotation.rotate(x), u - math.floor(u / 256) * 256)
    light_vector(data, slot + 1, rotation.rotate(z), v - math.floor(v / 256) * 256)
    // Keep absolute coordinates out of the repeating noise. Only a
    // custom front needs world XZ at the projected point.
    light_vector(data, slot + 2, s.vec3(ox, oz, 1) * w.cloud_scale, w.time)
}

// Orthographic light camera. X/Y span the configured square, Z covers
// twice that distance to retain tall or distant offscreen casters. Snap
// the centre in absolute light space, then rebase in double precision.
def shadow_offset(axis: s.Vec3, center: s.Vec3, eye: s.Vec3, texel: float) -> float {
    let coordinate = axis.dot(center)
    let remainder = coordinate - math.round(coordinate / texel) * texel
    axis.dot(eye - center) + remainder
}

// Sample the same coarse lattice in world space even when a shadow
// window follows a moving camera. Work in integer texels so a sample
// always reconstructs at precisely the centre of the depth tap.
type SunMap = value { clip: s.Mat4, lattice: s.Vec3 }

// One large planar receiver can share a conservative disk shortlist per
// lattice cell. No world references survive the draw. The plane equation
// uses the same orthonormal light frame as shadow.frag, in units of span.
type DiskPlane = value { owner: long, equation: s.Vec4 }
def no_plane() -> DiskPlane { { owner: 0, equation: s.vec4(0, 0, 0, 0) } }

def disk_plane(m: MeshNode, eye: s.Vec3, sun: SunMap) -> DiskPlane {
    let model = m.node.matrix().relative(eye)
    let half = m.mesh.geometry.half
    let clip = sun.clip * model
    let scale = s.vec3(0.5, 0.5, -1)
    let x = clip.c0.xyz() * scale
    let y = clip.c1.xyz() * scale
    let z = clip.c2.xyz() * scale
    let p = clip.position() * scale
    let cross = x.cross(y)
    // Only a front-lit, non-mirrored XY plane covering a significant
    // fraction of the map. Leave grazing and ill-conditioned projections
    // on the general path; tiny receivers don't pay for the mask.
    if !(cross.z * half.x * half.y >= 0.015625 && cross.dot(z) > 0) { return no_plane() }
    let n = cross.unit()
    let d = -n.dot(p)
    if !(n.z > 0.1 && abs(d) < 1.25 && p.dot(p) < 256 && n.dot(z) > 1e-4 * z.length()) { return no_plane() }
    { owner: m.node.id, equation: s.vec4(n.x, n.y, n.z, d) }
}

// Extrude the eye's four sides up-sun. A plane facing the light already
// contains every such ray. For the other sides, add just enough of the
// horizontal floor inequality to make the new plane parallel to the ray.
// Both inequalities hold for every visible receiver, including lit air.
def caster_planes(planes: [s.Vec4], sides: [s.Vec4], map: SunMap, w: World, eye: s.Vec3) -> void {
    clip_planes(planes, map.clip)
    while planes.length > 6 { planes.pop() }
    if !w.receiver_floor { return }
    let dir = w.sun.unit()
    if dir.y <= 1e-8 { return }
    // Allow the PCF search ring, normal offset and limited back projection,
    // or the entire sphere of contributing bounce samples (plus rounding
    // for their midpoint depth taps). Depth spans twice the map width.
    let texel = w.shadow_span / w.shadow_map as float
    let reach = texel * max(8.0, w.indirect > 0 ? 3 * map.lattice.z + 1 : 0.0)
    for i in 0..4 {
        let p = sides[i]
        let lift = max(0.0, -p.xyz().dot(dir) / dir.y)
        p.y += lift
        p.w += lift * (eye.y - w.receiver_floor!) + reach * p.xyz().length()
        planes += p
    }
}

def lattice_phase(axis: s.Vec3, w: World, texel: float, pitch: float) -> float {
    let center = math.round(axis.dot(w.shadow_center) / texel)
    let first = math.floor((w.shadow_map as float + pitch) * 0.5) - center
    first - math.floor(first / pitch) * pitch
}

def shadow_projection(w: World, eye: s.Vec3) -> Result<SunMap, Error> {
    if w.receiver_floor && !math.is_finite(w.receiver_floor!) {
        fail err("shadow", "expected a finite receiver floor")
    }
    let span = w.shadow_span
    let center = w.shadow_center
    let texel = span / w.shadow_map as float
    let z = w.sun.unit()
    if !(texel > 0 && math.is_finite(span) && math.is_finite(center.dot(center)) && z.dot(z) > 0) {
        fail err("shadow", "expected positive finite span, finite centre and a nonzero sun direction")
    }
    // Rotate +Y into the light direction along the short arc. A switched
    // up vector rotates the whole texel grid (and the bounce samples)
    // abruptly as the sun crosses the zenith. Only -Y is singular.
    let k = z.x / max(0.01, 1 + z.y)
    let x = z.y < -0.99 ? s.vec3(0, 0, 1).cross(z).unit() : s.vec3(1 - k * z.x, -z.x, -k * z.z)
    let y = z.cross(x)
    let dx = shadow_offset(x, center, eye, texel)
    let dy = shadow_offset(y, center, eye, texel)
    let view = s.mat4(s.vec4(x.x, y.x, z.x, 0), s.vec4(x.y, y.y, z.y, 0), s.vec4(x.z, y.z, z.z, 0),
        s.vec4(dx, dy, z.dot(eye - center), 1))
    let half = span * 0.5
    let projection = s.ortho(-half, half, -half, half, -span, span)
    if let some(p) = projection {
        let pitch = max(1.0, math.round(min(0.8, span * 0.1) / texel))
        let lattice = s.vec3(lattice_phase(x, w, texel, pitch), lattice_phase(y, w, texel, pitch), pitch)
        let map: SunMap = { clip: p * view, lattice }
        return map
    }
    fail err("shadow", "invalid orthographic shadow span")
}
