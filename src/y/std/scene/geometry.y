import std.spatial as s;
import std.math;

/** Shared, read-only mesh. Interleaved f32 position XYZ, normal XYZ and UV
(bottom left origin), separate triangle indices and optional vertex colors
(empty means white). Local bounds include the rounded positions drawn. */
type Geometry = {
    id: long, vertices: [f32], indices: [long], colors: [Color], lower: s.Vec3, upper: s.Vec3, shape: str,
    center: s.Vec3, half: s.Vec3
}

/** Transform the origin as a point and the direction as a vector. Do not
renormalize after transforming: the ray parameter then survives scaling. */
type Ray = value { origin: s.Vec3, direction: s.Vec3 }
/** Local attributes at origin + distance * direction. Zero-based triangle. */
type Intersection = value { distance: float, triangle: long, uv: s.Vec2, normal: s.Vec3 }

let next_geometry_id = 1
const VERTEX_STRIDE = 8

def read_xyz(data: [f32], i: long) -> s.Vec3 {
    s.vec3(data[i] as float, data[i + 1] as float, data[i + 2] as float)
}

def read_uv(data: [f32], i: long) -> s.Vec2 {
    s.vec2(data[i + 6] as float, data[i + 7] as float)
}

def geometry_resource(shape: str, vertices: [f32], indices: [long], colors?: [Color]) -> Geometry {
    let lower = read_xyz(vertices, 0)
    let upper = lower
    for i in 1..len(vertices) / VERTEX_STRIDE {
        let p = read_xyz(vertices, i * VERTEX_STRIDE)
        lower = s.vec3(min(lower.x, p.x), min(lower.y, p.y), min(lower.z, p.z))
        upper = s.vec3(max(upper.x, p.x), max(upper.y, p.y), max(upper.z, p.z))
    }
    // Every placement projects the same local box onto three axes.
    // Derive its centre and half-extent once from the uploaded positions.
    { id: next_geometry_id++, vertices, indices, colors: colors ?? [], lower, upper, shape,
        center: (lower + upper) * 0.5, half: (upper - lower) * 0.5 }
}

def geometry_error(message: str) -> Error { { code: "geometry", message } }

// Validate the final f32 data, including any collapse during baking.
def check_triangles(vertices: [f32], indices: [long], colors: [Color]) -> Result<void, Error> {
    let count = len(vertices) / VERTEX_STRIDE
    if !count || len(vertices) % VERTEX_STRIDE != 0 || count > 0xffffffff {
        fail geometry_error("expected complete XYZ/normal/UV vertices")
    }
    if len(colors) && len(colors) != count { fail geometry_error("expected one color per vertex") }
    if !len(indices) || len(indices) % 3 != 0 || len(indices) > 0x7fffffff {
        fail geometry_error("expected complete indexed triangles")
    }
    for v in vertices {
        if !math.is_finite(v as float) { fail geometry_error("nonfinite vertex attribute") }
    }
    let zero = s.vec3(0, 0, 0)
    for i in 0..count {
        if read_xyz(vertices, i * VERTEX_STRIDE + 3) == zero {
            fail geometry_error(f"zero normal at vertex {i}")
        }
    }
    for i in indices {
        if i < 0 || i >= count { fail geometry_error(f"vertex index {i} out of range") }
    }
    for i in 0..len(indices) / 3 {
        let a = read_xyz(vertices, indices[i * 3] * VERTEX_STRIDE)
        let b = read_xyz(vertices, indices[i * 3 + 1] * VERTEX_STRIDE)
        let c = read_xyz(vertices, indices[i * 3 + 2] * VERTEX_STRIDE)
        if (b - a).cross(c - a) == zero { fail geometry_error(f"degenerate triangle {i}") }
    }
}

/** Copy XYZ/normal/UV vertices, zero-based triangle indices and optionally
one straight 0xAARRGGBB color per vertex. An empty color array means white.
Attributes must be finite, normals nonzero and triangles nondegenerate.
Texture coordinates outside the unit square are preserved. */
def triangles(vertices: [f32], indices: [long], colors?: [Color]) -> Result<Geometry, Error> {
    let paint = colors ?? []
    try check_triangles(vertices, indices, paint)
    geometry_resource("triangles", vertices[:], indices[:], paint[:])
}

def add_vertex(data: [f32], p: s.Vec3, n: s.Vec3, u: float, v: float) -> void {
    data += p.x as f32
    data += p.y as f32
    data += p.z as f32
    data += n.x as f32
    data += n.y as f32
    data += n.z as f32
    data += u as f32
    data += v as f32
}

def add_face(vertices: [f32], indices: [long], center: s.Vec3, right: s.Vec3, up: s.Vec3) -> void {
    let i = len(vertices) / VERTEX_STRIDE
    let n = right.cross(up).unit()
    add_vertex(vertices, center - right - up, n, 0, 0)
    add_vertex(vertices, center + right - up, n, 1, 0)
    add_vertex(vertices, center + right + up, n, 1, 1)
    add_vertex(vertices, center - right + up, n, 0, 1)
    indices += [i, i + 1, i + 2, i, i + 2, i + 3]
}

// Require a positive, normal f32 half-extent even on GPUs that flush subnormals.
def check_extent(extent: float) -> void {
    let narrowed = extent as f32
    assert narrowed >= 1.17549435e-38f && math.is_finite(narrowed as float), "invalid geometry extent"
}

/** Centered XY rectangle, facing +Z. Full width and height, U right, V up. */
def plane(width = 1.0, height = 1.0) -> Geometry {
    check_extent(width / 2)
    check_extent(height / 2)
    let vertices: [f32] = []
    let indices: [long] = []
    add_face(vertices, indices, s.vec3(0, 0, 0), s.vec3(width / 2, 0, 0), s.vec3(0, height / 2, 0))
    geometry_resource("plane", vertices, indices)
}

/** Centered box with full X/Y/Z dimensions. Each outward-facing side has
its own unit UV square and flat normal. */
def box(width = 1.0, height = 1.0, depth = 1.0) -> Geometry {
    check_extent(width / 2)
    check_extent(height / 2)
    check_extent(depth / 2)
    let x = s.vec3(width / 2, 0, 0)
    let y = s.vec3(0, height / 2, 0)
    let z = s.vec3(0, 0, depth / 2)
    let vertices: [f32] = []
    let indices: [long] = []
    add_face(vertices, indices, z, x, y)
    add_face(vertices, indices, -z, -x, y)
    add_face(vertices, indices, x, -z, y)
    add_face(vertices, indices, -x, z, y)
    add_face(vertices, indices, y, x, -z)
    add_face(vertices, indices, -y, x, z)
    geometry_resource("box", vertices, indices)
}

/** Closed Y-axis cylinder, optionally tapered. Use `top_radius: 0.0` for a
cone. U wraps once from +Z; V is height, including on both flat caps so
a height-weighted displacement doesn't open the rim. */
def cylinder(radius = 0.5, height = 1.0, segments = 16, top_radius?: float, smooth = false) -> Geometry {
    let top = top_radius ?? radius
    check_extent(radius)
    check_extent(height / 2)
    if top != 0 { check_extent(top) }
    assert segments >= 3 && segments <= 1024, "invalid cylinder tessellation"
    let vertices: [f32] = []
    let indices: [long] = []
    let up = s.vec3(0, 1, 0)
    let cap = up * (height / 2)
    add_vertex(vertices, -cap, -up, 0.5, 0)
    if top != 0 { add_vertex(vertices, cap, up, 0.5, 1) }
    let slope = up * ((radius - top) / height)
    let p = s.vec3(0, 0, 1)
    for i in 0..segments {
        let u = (i as float) / (segments as float)
        let v = ((i + 1) as float) / (segments as float)
        let q = i + 1 == segments ? s.vec3(0, 0, 1) : s.vec3(math.sin(v * math.tau), 0, math.cos(v * math.tau))
        let a = p * radius - cap
        let b = q * radius - cap
        let c = q * top + cap
        let d = p * top + cap
        let n = (b - a).cross(c - a).unit()
        let left = smooth ? (p + slope).unit() : n
        let right = smooth ? (q + slope).unit() : n
        let k = vertices.length / VERTEX_STRIDE
        add_vertex(vertices, a, -up, u, 0)
        add_vertex(vertices, b, -up, v, 0)
        indices += [0, k + 1, k]
        add_vertex(vertices, a, left, u, 0)
        add_vertex(vertices, b, right, v, 0)
        indices += [k + 2, k + 3, k + 4]
        if top == 0 {
            add_vertex(vertices, cap, (left + right).unit(), (u + v) / 2, 1)
        } else {
            add_vertex(vertices, c, right, v, 1)
            add_vertex(vertices, d, left, u, 1)
            add_vertex(vertices, c, up, v, 1)
            add_vertex(vertices, d, up, u, 1)
            indices += [k + 2, k + 4, k + 5, 1, k + 7, k + 6]
        }
        p = q
    }
    geometry_resource("cylinder", vertices, indices)
}

/** Flat annulus in XZ, facing +Y. U wraps once from +Z toward +X and
V runs from the inner to the outer edge. The hole has no triangles. */
def ring(inner = 0.4, outer = 0.5, segments = 48) -> Geometry {
    check_extent(inner)
    check_extent(outer)
    // Keep both edges distinct after narrowing positions to f32.
    assert outer - inner >= outer * 1e-6, "invalid ring radii"
    assert segments >= 3 && segments <= 1024, "invalid ring tessellation"
    let vertices: [f32] = []
    let indices: [long] = []
    let up = s.vec3(0, 1, 0)
    for i in 0..segments + 1 {
        let u = (i as float) / (segments as float)
        let axis = i == segments ? s.vec3(0, 0, 1) : s.vec3(math.sin(u * math.tau), 0, math.cos(u * math.tau))
        add_vertex(vertices, axis * inner, up, u, 0)
        add_vertex(vertices, axis * outer, up, u, 1)
        let k = i * 2
        if i < segments { indices += [k, k + 1, k + 3, k, k + 3, k + 2] }
    }
    geometry_resource("ring", vertices, indices)
}

/** Centered UV sphere, V from -Y to +Y, U = 0.5 at +Z. Duplicate the seam
at -Z but not its triangles. Use 3..1024 segments and 2..512 latitude bands. */
def sphere(radius = 0.5, segments = 24, rings = 12) -> Geometry {
    check_extent(radius)
    assert segments >= 3 && segments <= 1024 && rings >= 2 && rings <= 512, "invalid sphere tessellation"
    let vertices: [f32] = []
    let indices: [long] = []
    for row in 0..rings + 1 {
        let v = (row as float) / (rings as float)
        let latitude = (v - 0.5) * math.pi
        let r = row == 0 || row == rings ? 0.0 : math.cos(latitude)
        let y = math.sin(latitude)
        for col in 0..segments + 1 {
            let u = (col as float) / (segments as float)
            let angle = (u - 0.5) * math.tau
            let n = col == 0 || col == segments ? s.vec3(0, y, -r) : s.vec3(r * math.sin(angle), y, r * math.cos(angle))
            add_vertex(vertices, n * radius, n, u, v)
            if row == rings || col == segments { continue }
            let a = row * (segments + 1) + col
            let b = a + segments + 1
            // A pole collapses one of the two triangles in its grid cell.
            if row > 0 { indices += a; indices += a + 1; indices += b + 1 }
            if row + 1 < rings { indices += a; indices += b + 1; indices += b }
        }
    }
    geometry_resource("sphere", vertices, indices)
}

// Clip a parameter interval to a slab. Parallel rays on a boundary count;
// expand slightly to cover roundoff from inverse-transforming corner rays.
def clip_slab(span: s.Vec2, o: float, d: float, lo: float, hi: float) -> s.Vec2 {
    let pad = max(abs(lo), abs(hi)) * 1e-12
    if d == 0 {
        if o < lo - pad || o > hi + pad { return s.vec2(1, 0) }
        return span
    }
    let a = (lo - pad - o) / d
    let b = (hi + pad - o) / d
    s.vec2(max(span.x, min(a, b)), min(span.y, max(a, b)))
}

// Keep the running result inline; allocate the public option only once.
def no_hit(far: float) -> Intersection {
    { distance: far, triangle: -1, uv: s.vec2(0, 0), normal: s.vec3(0, 0, 0) }
}

// Two-sided Möller–Trumbore. Compute weights on the same rounded triangles
// sent to the GPU; capture alone may extend beyond their edges.
def triangle_hit(g: Geometry, ray: Ray, triangle: long, near: float, best: Intersection, extend: bool) -> Intersection {
    let i = g.indices[triangle * 3] * VERTEX_STRIDE
    let j = g.indices[triangle * 3 + 1] * VERTEX_STRIDE
    let k = g.indices[triangle * 3 + 2] * VERTEX_STRIDE
    let data = g.vertices
    let a = read_xyz(data, i)
    let ab = read_xyz(data, j) - a
    let ac = read_xyz(data, k) - a
    let p = ray.direction.cross(ac)
    let det = ab.dot(p)
    if det == 0 { return best }
    let offset = ray.origin - a
    let q = offset.cross(ab)
    let distance = ac.dot(q) / det
    if !math.is_finite(distance) || distance < near || distance > best.distance { return best }
    if best.triangle >= 0 && distance == best.distance { return best }
    let v = offset.dot(p) / det
    let w = ray.direction.dot(q) / det
    if !math.is_finite(v) || !math.is_finite(w) { return best }
    if !extend {
        if v < -1e-12 || w < -1e-12 || v + w > 1.0 + 1e-12 { return best }
        v = clamp(v, 0.0, 1.0)
        w = clamp(w, 0.0, 1.0 - v)
    }
    let u = 1.0 - v - w
    let uv = read_uv(data, i) * u + read_uv(data, j) * v + read_uv(data, k) * w
    if !math.is_finite(uv.x) || !math.is_finite(uv.y) { return best }
    let n = read_xyz(data, i + 3) * u + read_xyz(data, j + 3) * v + read_xyz(data, k + 3) * w
    if n == s.vec3(0, 0, 0) { n = ab.cross(ac) }
    { distance, triangle, uv, normal: n.unit() }
}

/** Closest two-sided local hit within inclusive, nonnegative ray parameters.
Equal distances favor the first triangle in the index buffer. */
def (g: Geometry) intersect(ray: Ray, near = 0.0, far = 1e30) -> Intersection? {
    if !(near >= 0 && far >= near) { return none }
    let o = ray.origin
    let d = ray.direction
    let span = clip_slab(s.vec2(near, far), o.x, d.x, g.lower.x, g.upper.x)
    span = clip_slab(span, o.y, d.y, g.lower.y, g.upper.y)
    span = clip_slab(span, o.z, d.z, g.lower.z, g.upper.z)
    if span.x > span.y { return none }
    let best = no_hit(far)
    for triangle in 0..len(g.indices) / 3 {
        best = triangle_hit(g, ray, triangle, near, best, false)
    }
    if best.triangle < 0 { return none }
    some(best)
}

/** Continue a captured drag on a triangle's infinite plane. Returns unclamped
UVs, or none for an invalid triangle, parallel ray or intersection behind it. */
def (g: Geometry) plane_uv(ray: Ray, triangle: long = 0) -> s.Vec2? {
    if triangle < 0 || triangle >= len(g.indices) / 3 { return none }
    let hit = triangle_hit(g, ray, triangle, 0, no_hit(math.inf), true)
    if hit.triangle < 0 { return none }
    some(hit.uv)
}
