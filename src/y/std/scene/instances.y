import std.spatial as s;
import std.color as clr;
import std.math;

// Rows of the affine transform followed by display RGBA. Keeping this in
// upload order also makes the CPU picker use exactly the GPU precision.
const INSTANCE_STRIDE = 16
let next_batch_id = 1

// Fine culling is only for static combined streams. Bound four adjacent
// records at once; source order, picking indices and coverage ranges stay
// intact. Use the same rounded affine rows as the enclosing batch.
const CLUSTER_STRIDE = 4 * INSTANCE_STRIDE

def enclose(a: Extents, b: Extents) -> Extents {
    { lo: s.vec3(min(a.lo.x, b.lo.x), min(a.lo.y, b.lo.y), min(a.lo.z, b.lo.z)),
      hi: s.vec3(max(a.hi.x, b.hi.x), max(a.hi.y, b.hi.y), max(a.hi.z, b.hi.z)) }
}

/** One draw of many copies of the same geometry and material. Transforms
are relative to `mesh.node`; put the node at the region's binary64 origin.
Treat fields other than the usual mesh properties and sway as read-only. */
type Batch = {
    mesh: MeshNode, id: long, data: [f32], revision: long, epoch: long, amplitude: float,
    lower: s.Vec3, upper: s.Vec3, nonopaque: long, combine: bool, clusters: [Extents]
}

/** Make an empty instance group. Split large, spatially dispersed groups
into regions for independent culling. For mostly static outdoor scenery,
`combine` joins compatible adjacent survivors per pass. Changing any
member or the visible set refreshes that whole combined buffer. */
def (w: World) batch(geometry: Geometry, material?: Material, combine = false) -> Batch {
    let mesh = w.mesh(geometry, material ?? new Material())
    let b: Batch = { mesh, id: next_batch_id++, data: [], revision: 0, epoch: 0, amplitude: 0,
        lower: s.vec3(0, 0, 0), upper: s.vec3(0, 0, 0), nonopaque: 0, combine, clusters: [] }
    mesh.batch = some(b)
    b
}

def (b: Batch) count() -> long { b.data.length / INSTANCE_STRIDE }

/** Replace instance tint alpha (0..255) on [first, end). Keeps indices,
RGB, transforms and bounds; unchanged ranges do not trigger an upload. */
def (b: Batch) coverage(first: long, end: long, alpha: long) -> void {
    assert first >= 0 && first <= end && end <= b.count(), "invalid instance range"
    assert alpha >= 0 && alpha <= 255, "expected alpha in [0,255]"
    let value = alpha as f32 / 255.0f
    let changed = false
    for i in first..end {
        let k = (i + 1) * INSTANCE_STRIDE - 1
        if b.data[k] == value { continue }
        if value == 1f { b.nonopaque-- }
        else if b.data[k] == 1f { b.nonopaque++ }
        b.data[k] = value
        changed = true
    }
    if changed { b.revision++; b.mesh.node.world.revision++; }
}

/** Vertex sway, weighted by V. Advance `world.time` (seconds) to animate.
Picking uses the undeformed geometry. */
def (b: Batch) get sway() -> float { b.amplitude }
def (b: Batch) set sway(v: float) -> void {
    assert math.is_finite(v) && v >= 0, "expected a finite, nonnegative sway"
    if b.amplitude != v { b.amplitude = v; b.mesh.node.world.revision++; }
}

def (b: Batch) clear() -> void {
    let a = b.data
    if !a.length { return }
    let world = b.mesh.node.world
    // Native code lowers this f32 pop loop to a single length reset,
    // retaining the backing store and all aliases of the stream.
    while a.length { a.pop() }
    while b.clusters.length { b.clusters.pop() }
    b.nonopaque = 0
    b.epoch = b.epoch + 1
    world.revision = world.revision + 1
    b.revision = b.revision + 1;
}

type InstanceInterval = value { lo: float, hi: float }

// Project the local box using the exact f32 coefficients that will be drawn.
def instance_row(g: Geometry, x: f32, y: f32, z: f32, w: f32) -> InstanceInterval {
    let a = x as float
    let b = y as float
    let c = z as float
    let d = w as float
    // The sum is finite iff all four rounded coefficients are finite:
    // even four maximal f32 values cannot overflow binary64.
    assert math.is_finite((a + b) + (c + d)), "invalid instance transform"
    let mid = a * g.center.x + b * g.center.y + c * g.center.z + d
    let r = abs(a) * g.half.x + abs(b) * g.half.y + abs(c) * g.half.z;
    { lo: mid - r, hi: mid + r }
}

def instance_matrix(b: Batch, i: long) -> s.Mat4 {
    let data = b.data
    let k = i * INSTANCE_STRIDE
    s.mat4(s.vec4(data[k], data[k + 4], data[k + 8], 0),
        s.vec4(data[k + 1], data[k + 5], data[k + 9], 0),
        s.vec4(data[k + 2], data[k + 6], data[k + 10], 0),
        s.vec4(data[k + 3], data[k + 7], data[k + 11], 1))
}

/** Append one local affine transform. Its index stays stable until clear. */
def (b: Batch) append(transform: s.Mat4, tint: Color = 0xffffffff) -> void {
    let a = b.data
    assert transform.c0.w == 0.0 && transform.c1.w == 0.0 && transform.c2.w == 0.0 && transform.c3.w == 1.0,
        "expected an affine instance transform"
    let first = a.length == 0
    let mesh = b.mesh
    let world = mesh.node.world
    let g = mesh.mesh.geometry
    // Transpose and round once. Keep the coefficients live for both
    // bounds and upload so the whole instance takes one array extension.
    let xx = transform.c0.x as f32
    let xy = transform.c1.x as f32
    let xz = transform.c2.x as f32
    let xw = transform.c3.x as f32
    let yx = transform.c0.y as f32
    let yy = transform.c1.y as f32
    let yz = transform.c2.y as f32
    let yw = transform.c3.y as f32
    let zx = transform.c0.z as f32
    let zy = transform.c1.z as f32
    let zz = transform.c2.z as f32
    let zw = transform.c3.z as f32
    let x = instance_row(g, xx, xy, xz, xw)
    let y = instance_row(g, yx, yy, yz, yw)
    let z = instance_row(g, zx, zy, zz, zw)
    let alpha = clr.alpha(tint)
    if alpha != 255 { b.nonopaque = b.nonopaque + 1 }
    a += [xx, xy, xz, xw, yx, yy, yz, yw, zx, zy, zz, zw,
          (clr.red(tint) as f32) / 255.0f, (clr.green(tint) as f32) / 255.0f,
          (clr.blue(tint) as f32) / 255.0f, (alpha as f32) / 255.0f]
    if first {
        b.lower = s.vec3(x.lo, y.lo, z.lo)
        b.upper = s.vec3(x.hi, y.hi, z.hi)
    } else {
        // Most instances don't expand the batch. Only zero ties can
        // differ in sign; leave those to min and max.
        if x.lo < b.lower.x || x.lo == 0 { b.lower.x = min(b.lower.x, x.lo) }
        if y.lo < b.lower.y || y.lo == 0 { b.lower.y = min(b.lower.y, y.lo) }
        if z.lo < b.lower.z || z.lo == 0 { b.lower.z = min(b.lower.z, z.lo) }
        if x.hi > b.upper.x || x.hi == 0 { b.upper.x = max(b.upper.x, x.hi) }
        if y.hi > b.upper.y || y.hi == 0 { b.upper.y = max(b.upper.y, y.hi) }
        if z.hi > b.upper.z || z.hi == 0 { b.upper.z = max(b.upper.z, z.hi) }
    }
    if b.combine {
        let box: Extents = { lo: s.vec3(x.lo, y.lo, z.lo), hi: s.vec3(x.hi, y.hi, z.hi) }
        let i = (a.length - 1) / CLUSTER_STRIDE
        if i == b.clusters.length { b.clusters += box }
        else { b.clusters[i] = enclose(b.clusters[i], box) }
    }
    world.revision = world.revision + 1
    b.revision = b.revision + 1;
}

/** Append one local position with optional scale, tint and rotation. */
def (b: Batch) place(at: s.Vec3, size?: s.Vec3, tint: Color = 0xffffffff, orientation?: s.Quat) -> void {
    let scale = size ?? s.vec3(1, 1, 1)
    if let some(q) = orientation { b.append(s.trs(at, q, scale), tint); return }
    // Exactly the columns of trs with identity rotation. Scale the
    // zeros too, including w, for reflections and nonfinite scales.
    let x = 0.0 * scale.x
    let y = 0.0 * scale.y
    let z = 0.0 * scale.z
    b.append({ c0: { x: scale.x, y: x, z: x, w: x }, c1: { x: y, y: scale.y, z: y, w: y },
               c2: { x: z, y: z, z: scale.z, w: z }, c3: { x: at.x, y: at.y, z: at.z, w: 1 } }, tint)
}

// Plane support of the local AABB. Works under arbitrary parent shear;
// transformed corners behind the eye don't require a special case.
// Extract the six clip inequalities once per view, not per batch.
def clip_planes(planes: [s.Vec4], m: s.Mat4) -> void {
    let w = s.vec4(m.c0.w, m.c1.w, m.c2.w, m.c3.w)
    let x = s.vec4(m.c0.x, m.c1.x, m.c2.x, m.c3.x)
    let y = s.vec4(m.c0.y, m.c1.y, m.c2.y, m.c3.y)
    let z = s.vec4(m.c0.z, m.c1.z, m.c2.z, m.c3.z)
    planes[0] = w + x
    planes[1] = w - x
    planes[2] = w + y
    planes[3] = w - y
    planes[4] = w + z
    planes[5] = w - z
}

def (b: Batch) in_view(planes: [s.Vec4], eye: s.Vec3) -> bool {
    if !b.data.length { return false }
    let m = b.mesh.node.matrix()
    let x = m.c3.x - eye.x
    let y = m.c3.y - eye.y
    let z = m.c3.z - eye.z
    let margin = 2 * b.amplitude
    // Pull each plane back through the affine transform. The extreme
    // local corner gives an exact support test even for shear, reflection
    // or singular scale. Stop at the first separating plane.
    for p in planes {
        let u = p.x * m.c0.x + p.y * m.c0.y + p.z * m.c0.z
        let v = p.x * m.c1.x + p.y * m.c1.y + p.z * m.c1.z
        let w = p.x * m.c2.x + p.y * m.c2.y + p.z * m.c2.z
        let top = u * (u < 0 ? b.lower.x - margin : b.upper.x + margin)
                + v * (v < 0 ? b.lower.y - margin : b.upper.y + margin)
                + w * (w < 0 ? b.lower.z - margin : b.upper.z + margin)
        if top + (p.x * x + p.y * y + p.z * z + p.w) < -1e-5 { return false }
    }
    true
}
