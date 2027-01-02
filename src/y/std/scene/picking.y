import std.spatial as s;
import std.math;

// The CPU picker and GPU share the lens, orientation and rebased coordinates.
// Ignore scale in the lens, but do not guess a rotation from a sheared camera.
type Lens = value { eye: s.Vec3, rotation: s.Quat, projection: s.Mat4, clip: s.Mat4, near: float, far: float }
def lens(c: CameraNode, width: long, height: long) -> Result<Lens, Error> {
    if !c.node.alive { fail err("removed", "camera was removed") }
    if width <= 0 || height <= 0 { fail err("size", "expected positive view dimensions") }
    let pose = c.node.matrix().decompose()
    if !pose { fail err("transform", "camera transform is singular or sheared") }
    let z = c.camera
    let p = s.perspective(c.fov, (width as float) / (height as float), z.near, z.far)
    if !p { fail err("lens", "expected 0 < fov < pi and 0 < near < far") }
    let q = pose!.orientation
    let view = s.trs(s.vec3(0, 0, 0), q.inverse(), s.vec3(1, 1, 1))
    let result: Lens = { eye: pose!.position, rotation: q, projection: p!, clip: p! * view, near: z.near, far: z.far }
    result
}

def screen_point(l: Lens, point: s.Vec3, width: long, height: long) -> s.Vec2? {
    // As in screen_scale, evaluate only the rows we need. Keep the
    // multiply-add order of clip * vec4(point - eye, 1) at the depth planes.
    let x = point.x - l.eye.x
    let y = point.y - l.eye.y
    let z = point.z - l.eye.z
    let m = l.clip
    let depth = m.c0.w * x + m.c1.w * y + m.c2.w * z + m.c3.w
    if !(depth >= l.near && depth <= l.far) { return none }
    let horizontal = m.c0.x * x + m.c1.x * y + m.c2.x * z + m.c3.x
    let vertical = m.c0.y * x + m.c1.y * y + m.c2.y * z + m.c3.y
    some(s.vec2((1 + horizontal / depth) * (width as float) * 0.5, (1 - vertical / depth) * (height as float) * 0.5))
}

/** Project to top-left pixels in the supplied rectangle. X and Y may be
outside it; none means invalid camera or outside its depth range. */
def (c: CameraNode) project(point: s.Vec3, width: long, height: long) -> s.Vec2? {
    let l = try lens(c, width, height) catch { _ => { return none; } }
    screen_point(l, point, width, height)
}

/** Read-only projection snapshot. Holds no references to live scene nodes. */
type Frustum = { lens: Lens, width: long, height: long, expand_x: float, expand_y: float, focal: float }

/** Compute the camera transform once for many visibility, detail and label
queries. Take a new snapshot if the camera or view dimensions change. */
def (c: CameraNode) frustum(width: long, height: long) -> Result<Frustum, Error> {
    let l = try lens(c, width, height)
    let x = l.projection.c0.x
    let y = l.projection.c1.y
    // The normal of a side plane in eye space has components (±x, 0, -1)
    // or (0, ±y, -1). Projecting only the center + radius misses silhouettes
    // at grazing angles. Rotation and rebasing preserve sphere radii.
    { lens: l, width, height, expand_x: math.hypot(x, 1), expand_y: math.hypot(y, 1), focal: y * (height as float) * 0.5 }
}

/** Pixels per world unit parallel to the image plane at the center's
depth (clamped to near). Zero if a plane excludes the entire sphere.
Conservative at corners; does not test occlusion or shadow visibility. */
def (f: Frustum) screen_scale(center: s.Vec3, radius = 0.0) -> float {
    if !(radius >= 0 && math.is_finite(radius)) { return 0 }
    // Test depth before projecting either side coordinate. The clip-space
    // Z component and perspective divide are unnecessary for this test.
    let x = center.x - f.lens.eye.x
    let y = center.y - f.lens.eye.y
    let z = center.z - f.lens.eye.z
    let m = f.lens.clip
    let depth = m.c0.w * x + m.c1.w * y + m.c2.w * z + m.c3.w
    if !(depth >= f.lens.near - radius && depth <= f.lens.far + radius) { return 0 }
    let limit = depth + 1e-12 * abs(depth)
    let horizontal = m.c0.x * x + m.c1.x * y + m.c2.x * z + m.c3.x
    if !(abs(horizontal) <= limit + f.expand_x * radius) { return 0 }
    let vertical = m.c0.y * x + m.c1.y * y + m.c2.y * z + m.c3.y
    if !(abs(vertical) <= limit + f.expand_y * radius) { return 0 }
    f.focal / max(f.lens.near, depth)
}

/** A point or world-space bounding sphere may intersect this view. */
def (f: Frustum) intersects(center: s.Vec3, radius = 0.0) -> bool { f.screen_scale(center, radius) > 0 }

/** Same projection and depth convention as CameraNode.project. */
def (f: Frustum) project(point: s.Vec3) -> s.Vec2? { screen_point(f.lens, point, f.width, f.height) }

def sight(l: Lens, x: float, y: float, w: long, h: long) -> s.Vec3 {
    s.vec3((x * 2 / (w as float) - 1) / l.projection.c0.x, (1 - y * 2 / (h as float)) / l.projection.c1.y, -1).unit()
}

/** A normalized world ray. Continuous coordinates have the origin at the
upper left edge, so the center of the first pixel is (0.5, 0.5). */
def (c: CameraNode) ray(x: float, y: float, width: long, height: long) -> Ray? {
    let l = try lens(c, width, height) catch { _ => { return none; } }
    let r: Ray = { origin: l.eye, direction: l.rotation.rotate(sight(l, x, y, width, height)) }
    some(r)
}

/** The closest blocking triangle and its interpolated mesh coordinates. */
type Hit = {
    mesh: MeshNode, geometry: Geometry, triangle: long, distance: float, point: s.Vec3, uv: s.Vec2,
    // Index within mesh.batch, or -1 for an ordinary mesh.
    instance: long, epoch: long
}

def local_ray(m: MeshNode, ray: Ray) -> Ray? {
    let inv = m.node.matrix().relative(ray.origin).inverse()
    if !inv { return none }
    let r: Ray = { origin: inv!.position(), direction: inv!.direction(ray.direction) }
    some(r)
}

def instance_ray(b: Batch, i: long, ray: Ray) -> Ray? {
    let inv = instance_matrix(b, i).inverse()
    if !inv { return none }
    let local: Ray = { origin: inv!.point(ray.origin), direction: inv!.direction(ray.direction) }
    some(local)
}

def hits_bounds(b: Batch, ray: Ray, near: float, far: float) -> bool {
    let o = ray.origin
    let d = ray.direction
    let span = clip_slab(s.vec2(near, far), o.x, d.x, b.lower.x, b.upper.x)
    span = clip_slab(span, o.y, d.y, b.lower.y, b.upper.y)
    span = clip_slab(span, o.z, d.z, b.lower.z, b.upper.z)
    span.x <= span.y
}

/** Intersect visible, blocking triangles in world space. For non-unit
custom directions distance and the clipping limits are ray parameters. */
def (w: World) pick_ray(ray: Ray, near = 0.0, far = 1e30) -> Hit? {
    let hit: Hit? = none
    for m in w.meshes {
        if !m.blocks || !m.node.active() { continue }
        let r = local_ray(m, ray)
        if !r { continue }
        let g = m.mesh.geometry
        let copies = 1
        let epoch = 0
        if let some(b) = m.batch {
            copies = b.count()
            epoch = b.epoch
            if !copies || !hits_bounds(b, r!, near, far) { continue }
        }
        for j in 0..copies {
            let local = r!
            if let some(b) = m.batch {
                let instance = instance_ray(b, j, local)
                if !instance { continue }
                local = instance!
            }
            if let some(i) = g.intersect(local, near, far) {
                if hit != none && i.distance >= far { continue }
                far = i.distance
                let h: Hit = { mesh: m, geometry: g, triangle: i.triangle, distance: far,
                    point: ray.origin + ray.direction * far, uv: i.uv, instance: m.batch != none ? j : -1, epoch }
                hit = some(h)
            }
        }
    }
    hit
}

/** Pick inside the viewport, respecting the actual near and far planes. */
def (c: CameraNode) pick(x: float, y: float, width: long, height: long) -> Hit? {
    if !(x >= 0 && y >= 0 && x < width as float && y < height as float) { return none }
    let l = try lens(c, width, height) catch { _ => { return none; } }
    let dir = sight(l, x, y, width, height)
    let r: Ray = { origin: l.eye, direction: l.rotation.rotate(dir) }
    c.node.world.pick_ray(r, -l.near / dir.z, -l.far / dir.z)
}

/** Continue capture without re-picking other objects. Use actual UVs when
still over the mesh, otherwise extend the pressed triangle's plane. */
def (h: Hit) drag_uv(ray: Ray) -> s.Vec2? {
    if !h.mesh.node.active() || h.mesh.mesh.geometry != h.geometry { return none }
    let r = local_ray(h.mesh, ray)
    if !r { return none }
    if let some(b) = h.mesh.batch {
        if b.epoch != h.epoch || h.instance < 0 || h.instance >= b.count() { return none }
        r = instance_ray(b, h.instance, r!)
        if !r { return none }
    }
    if let some(i) = h.geometry.intersect(r!) { return some(i.uv) }
    h.geometry.plane_uv(r!, h.triangle)
}
