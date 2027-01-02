// Binary64 spatial math. Right handed, +Y up, local forward -Z, radians.
// Column vectors: A * B applies B first. Vector products are componentwise;
// use dot and cross explicitly. No implicit narrowing, including at upload.
import std.math;

export {
    Angle, deg, rad, Vec2, Vec3, Vec4, Quat, Mat4, TRS,
    vec2, vec3, vec4, xyz, dot, cross, length, unit,
    quat, identity_quat, axis_angle, euler, to_euler, look, rotate, inverse,
    mat4, identity, trs, point, direction, position, decompose, perspective, ortho,
    relative, write_f32, to_f32
};

/** Angles are always stored in radians. Bare floats have the same meaning. */
type Angle = float
def deg(degrees: float) -> Angle { degrees * (math.pi / 180) }
def rad(radians: float) -> Angle { radians }

type Vec2 = value { x: float, y: float }
type Vec3 = value { x: float, y: float, z: float }
type Vec4 = value { x: float, y: float, z: float, w: float }
/** Scalar w, imaginary components i, j, k along X, Y, Z. */
type Quat = value { w: float, i: float, j: float, k: float }
/** Four columns. For affine transforms c3.xyz() is the translation. */
type Mat4 = value { c0: Vec4, c1: Vec4, c2: Vec4, c3: Vec4 }
type TRS = value { position: Vec3, orientation: Quat, scale: Vec3 }

def vec2(x: float, y: float) -> Vec2 { { x, y } }
def vec3(x: float, y: float, z: float) -> Vec3 { { x, y, z } }
def vec4(x: float, y: float, z: float, w: float) -> Vec4 { { x, y, z, w } }
def (v: Vec4) xyz() -> Vec3 { vec3(v.x, v.y, v.z) }

def (a: Vec2) + (b: Vec2) -> Vec2 { vec2(a.x + b.x, a.y + b.y) }
def (a: Vec2) - (b: Vec2) -> Vec2 { vec2(a.x - b.x, a.y - b.y) }
def -(a: Vec2) -> Vec2 { vec2(-a.x, -a.y) }
def (a: Vec2) * (b: Vec2) -> Vec2 { vec2(a.x * b.x, a.y * b.y) }
def (a: Vec2) * (s: float) -> Vec2 { vec2(a.x * s, a.y * s) }
def (s: float) * (a: Vec2) -> Vec2 { a * s }
def (a: Vec2) / (s: float) -> Vec2 { vec2(a.x / s, a.y / s) }
def (a: Vec2) dot(b: Vec2) -> float { a.x * b.x + a.y * b.y }

def (a: Vec3) + (b: Vec3) -> Vec3 { vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
def (a: Vec3) - (b: Vec3) -> Vec3 { vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
def -(a: Vec3) -> Vec3 { vec3(-a.x, -a.y, -a.z) }
def (a: Vec3) * (b: Vec3) -> Vec3 { vec3(a.x * b.x, a.y * b.y, a.z * b.z) }
def (a: Vec3) * (s: float) -> Vec3 { vec3(a.x * s, a.y * s, a.z * s) }
def (s: float) * (a: Vec3) -> Vec3 { a * s }
def (a: Vec3) / (s: float) -> Vec3 { vec3(a.x / s, a.y / s, a.z / s) }
def (a: Vec3) dot(b: Vec3) -> float { a.x * b.x + a.y * b.y + a.z * b.z }
def (a: Vec3) cross(b: Vec3) -> Vec3 {
    vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

def (a: Vec4) + (b: Vec4) -> Vec4 { vec4(a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w) }
def (a: Vec4) - (b: Vec4) -> Vec4 { vec4(a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w) }
def -(a: Vec4) -> Vec4 { vec4(-a.x, -a.y, -a.z, -a.w) }
def (a: Vec4) * (b: Vec4) -> Vec4 { vec4(a.x * b.x, a.y * b.y, a.z * b.z, a.w * b.w) }
def (a: Vec4) * (s: float) -> Vec4 { vec4(a.x * s, a.y * s, a.z * s, a.w * s) }
def (s: float) * (a: Vec4) -> Vec4 { a * s }
def (a: Vec4) / (s: float) -> Vec4 { vec4(a.x / s, a.y / s, a.z / s, a.w / s) }
def (a: Vec4) dot(b: Vec4) -> float { a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w }

// Rescale before squaring extreme components, not after the sum has
// overflowed or lost precision to underflow. Division works for subnormals
// even when the reciprocal is unrepresentable.
def max_abs(a: Vec2) -> float { max(abs(a.x), abs(a.y)) }
def max_abs(a: Vec3) -> float { max(max(abs(a.x), abs(a.y)), abs(a.z)) }
def max_abs(a: Vec4) -> float { max(max(abs(a.x), abs(a.y)), max(abs(a.z), abs(a.w))) }
def safe_square(n: float) -> bool { n >= 1e-300 && math.is_finite(n) }

def (a: Vec2) length() -> float { math.hypot(a.x, a.y) }
def (a: Vec3) length() -> float {
    let n = a.dot(a)
    if safe_square(n) { return math.sqrt(n) }
    let s = max_abs(a)
    if s == 0 || !math.is_finite(s) { return s }
    let b = a / s
    s * math.sqrt(b.dot(b))
}
def (a: Vec4) length() -> float {
    let n = a.dot(a)
    if safe_square(n) { return math.sqrt(n) }
    let s = max_abs(a)
    if s == 0 || !math.is_finite(s) { return s }
    let b = a / s
    s * math.sqrt(b.dot(b))
}

/** Normalize a finite vector. A zero vector stays zero. */
def (a: Vec2) unit() -> Vec2 {
    let n = a.dot(a)
    if safe_square(n) { return a / math.sqrt(n) }
    let s = max_abs(a)
    if s == 0 { return a }
    let b = a / s
    b / math.sqrt(b.dot(b))
}
def (a: Vec3) unit() -> Vec3 {
    let n = a.dot(a)
    if safe_square(n) { return a / math.sqrt(n) }
    let s = max_abs(a)
    if s == 0 { return a }
    let b = a / s
    b / math.sqrt(b.dot(b))
}
def (a: Vec4) unit() -> Vec4 {
    let n = a.dot(a)
    if safe_square(n) { return a / math.sqrt(n) }
    let s = max_abs(a)
    if s == 0 { return a }
    let b = a / s
    b / math.sqrt(b.dot(b))
}

def quat(w: float, x: float, y: float, z: float) -> Quat { { w, i: x, j: y, k: z } }
def identity_quat() -> Quat { quat(1, 0, 0, 0) }

/** Normalize for rotation; the zero quaternion denotes no rotation. */
def (q: Quat) unit() -> Quat {
    let v = vec4(q.i, q.j, q.k, q.w).unit()
    if v == vec4(0, 0, 0, 0) { return identity_quat() }
    quat(v.w, v.x, v.y, v.z)
}

/** Hamilton product. For orientations, the right operand acts first. */
def (a: Quat) * (b: Quat) -> Quat {
    quat(a.w * b.w - a.i * b.i - a.j * b.j - a.k * b.k,
         a.w * b.i + a.i * b.w + a.j * b.k - a.k * b.j,
         a.w * b.j - a.i * b.k + a.j * b.w + a.k * b.i,
         a.w * b.k + a.i * b.j - a.j * b.i + a.k * b.w)
}

/** Multiplicative inverse for nonzero quaternions; zero gives identity. */
def (q: Quat) inverse() -> Quat {
    let v = vec4(-q.i, -q.j, -q.k, q.w)
    let s = max_abs(v)
    if s == 0 { return identity_quat() }
    let a = v / s
    let b = a / a.dot(a) / s
    quat(b.w, b.x, b.y, b.z)
}

def (q: Quat) rotate(v: Vec3) -> Vec3 {
    let r = q.unit()
    let u = vec3(r.i, r.j, r.k)
    let t = u.cross(v) * 2
    v + t * r.w + u.cross(t)
}

/** Right-hand rotation in radians. The axis need not be unit; zero gives identity. */
def axis_angle(axis: Vec3, radians: float) -> Quat {
    if axis == vec3(0, 0, 0) { return identity_quat() }
    let v = axis.unit() * math.sin(radians * 0.5)
    quat(math.cos(radians * 0.5), v.x, v.y, v.z)
}

/** Rotate around fixed axes X, then Y, then Z: Rz * Ry * Rx. */
def euler(x: float, y: float, z: float) -> Quat {
    let rx = quat(math.cos(x * 0.5), math.sin(x * 0.5), 0, 0)
    let ry = quat(math.cos(y * 0.5), 0, math.sin(y * 0.5), 0)
    let rz = quat(math.cos(z * 0.5), 0, 0, math.sin(z * 0.5));
    (rz * ry * rx).unit()
}

def principal(angle: float) -> float {
    if angle > math.pi { return angle - math.tau }
    if angle < -math.pi { return angle + math.tau }
    angle
}

/** Equivalent fixed XYZ angles. Y lies in [-pi/2, pi/2]; at lock X is zero. */
def (q: Quat) to_euler() -> Vec3 {
    // Recover (X-Z)/2 and (X+Z)/2 directly. Near lock one is ill-defined,
    // but errors in that angle cancel rather than perturbing the other one.
    let r = q.unit()
    let d = vec2(r.w + r.j, r.i - r.k)
    let s = vec2(r.w - r.j, r.i + r.k)
    let a = math.atan2(d.y, d.x)
    let b = math.atan2(s.y, s.x)
    let dl = d.length()
    let sl = s.length()
    if sl < 1e-14 { return vec3(0, math.pi * 0.5, principal(-2 * a)) }
    if dl < 1e-14 { return vec3(0, -math.pi * 0.5, principal(2 * b)) }
    vec3(principal(a + b), 2 * math.atan2(dl, sl) - math.pi * 0.5, principal(b - a))
}

// Orthonormal, right-handed columns. Select a large component to avoid
// division by a vanishing scalar at half turns.
def from_basis(x: Vec3, y: Vec3, z: Vec3) -> Quat {
    let trace = x.x + y.y + z.z
    if trace > 0 {
        return quat(1 + trace, y.z - z.y, z.x - x.z, x.y - y.x).unit()
    }
    if x.x >= y.y && x.x >= z.z {
        return quat(y.z - z.y, 1 + x.x - y.y - z.z, x.y + y.x, x.z + z.x).unit()
    }
    if y.y >= z.z {
        return quat(z.x - x.z, x.y + y.x, 1 - x.x + y.y - z.z, y.z + z.y).unit()
    }
    quat(x.y - y.x, x.z + z.x, y.z + z.y, 1 - x.x - y.y + z.z).unit()
}

def finite(v: Vec3) -> bool { math.is_finite(v.x) && math.is_finite(v.y) && math.is_finite(v.z) }
def finite(v: Vec4) -> bool { finite(v.xyz()) && math.is_finite(v.w) }
def finite(m: Mat4) -> bool { finite(m.c0) && finite(m.c1) && finite(m.c2) && finite(m.c3) }

/** Orient local -Z along direction, +Y toward up. No orientation for zero,
nonfinite or nearly parallel inputs (sine of their angle <= 1e-12). */
def look(direction: Vec3, up: Vec3) -> Quat? {
    if !finite(direction) || !finite(up) { return none }
    let z = -direction.unit()
    let right = up.unit().cross(z)
    if right.dot(right) <= 1e-24 { return none }
    let x = right.unit()
    some(from_basis(x, z.cross(x), z))
}
def look(direction: Vec3) -> Quat? { look(direction, vec3(0, 1, 0)) }

def mat4(c0: Vec4, c1: Vec4, c2: Vec4, c3: Vec4) -> Mat4 { { c0, c1, c2, c3 } }
def identity() -> Mat4 {
    mat4(vec4(1, 0, 0, 0), vec4(0, 1, 0, 0), vec4(0, 0, 1, 0), vec4(0, 0, 0, 1))
}

def (m: Mat4) * (v: Vec4) -> Vec4 { m.c0 * v.x + m.c1 * v.y + m.c2 * v.z + m.c3 * v.w }
def (a: Mat4) * (b: Mat4) -> Mat4 { mat4(a * b.c0, a * b.c1, a * b.c2, a * b.c3) }

def (m: Mat4) position() -> Vec3 { m.c3.xyz() }
/** Affine vector transform (w = 0); does not normalize. */
def (m: Mat4) direction(v: Vec3) -> Vec3 { (m.c0 * v.x + m.c1 * v.y + m.c2 * v.z).xyz() }
/** Affine point transform (w = 1). For projection use m * Vec4 and divide by w. */
def (m: Mat4) point(v: Vec3) -> Vec3 { m.direction(v) + m.position() }

/** Local transform T * R * S; scale acts along the local axes before rotation. */
def trs(position: Vec3, orientation: Quat, scale: Vec3) -> Mat4 {
    let q = orientation.unit()
    let xx = 2 * q.i * q.i
    let yy = 2 * q.j * q.j
    let zz = 2 * q.k * q.k
    let xy = 2 * q.i * q.j
    let xz = 2 * q.i * q.k
    let yz = 2 * q.j * q.k
    let wx = 2 * q.w * q.i
    let wy = 2 * q.w * q.j
    let wz = 2 * q.w * q.k
    mat4(vec4(1 - yy - zz, xy + wz, xz - wy, 0) * scale.x,
         vec4(xy - wz, 1 - xx - zz, yz + wx, 0) * scale.y,
         vec4(xz + wy, yz - wx, 1 - xx - yy, 0) * scale.z,
         vec4(position.x, position.y, position.z, 1))
}

def affine(m: Mat4) -> bool {
    m.c0.w == 0 && m.c1.w == 0 && m.c2.w == 0 && m.c3.w == 1 && finite(m)
}

/** Invert a finite affine transform, including shear. No inverse for singular
or nearly coplanar axes (scaled determinant <= 1e-12) or nonfinite results. */
def (m: Mat4) inverse() -> Mat4? {
    if !affine(m) { return none }
    // Factor out each column's scale first. A tiny or huge determinant
    // alone says nothing about singularity when units change.
    let sx = max_abs(m.c0.xyz())
    let sy = max_abs(m.c1.xyz())
    let sz = max_abs(m.c2.xyz())
    if sx == 0 || sy == 0 || sz == 0 { return none }
    let x = m.c0.xyz() / sx
    let y = m.c1.xyz() / sy
    let z = m.c2.xyz() / sz
    let yz = y.cross(z)
    let det = x.dot(yz)
    if abs(det) <= 1e-12 { return none }
    let a = yz / det / sx
    let b = z.cross(x) / det / sy
    let c = x.cross(y) / det / sz
    let t = -m.position()
    let result = mat4(vec4(a.x, b.x, c.x, 0), vec4(a.y, b.y, c.y, 0),
                      vec4(a.z, b.z, c.z, 0), vec4(a.dot(t), b.dot(t), c.dot(t), 1))
    if !finite(result) { return none }
    some(result)
}

/** Recover an equivalent TRS. Odd reflections go on X. Reject singular,
nonfinite, projective or sheared matrices (unit column dot > 1e-10). */
def (m: Mat4) decompose() -> TRS? {
    if !affine(m) { return none }
    let sx = m.c0.xyz().length()
    let sy = m.c1.xyz().length()
    let sz = m.c2.xyz().length()
    if sx == 0 || sy == 0 || sz == 0 || !finite(vec3(sx, sy, sz)) { return none }
    let x = m.c0.xyz() / sx
    let y = m.c1.xyz() / sy
    let z = m.c2.xyz() / sz
    if abs(x.dot(y)) > 1e-10 || abs(y.dot(z)) > 1e-10 || abs(z.dot(x)) > 1e-10 { return none }
    if x.cross(y).dot(z) < 0 {
        x = -x
        sx = -sx
    }
    let parts: TRS = { position: m.position(), orientation: from_basis(x, y, z), scale: vec3(sx, sy, sz) }
    some(parts)
}

/** Vertical FOV in (0, pi), width/height aspect and 0 < near < far.
View -Z distances near and far map to NDC depths -1 and +1 after division. */
def perspective(fov_y: float, aspect: float, near: float, far: float) -> Mat4? {
    if !(fov_y > 0 && fov_y < math.pi && aspect > 0 && near > 0 && far > near) { return none }
    if !math.is_finite(far) { return none }
    let y = 1 / math.tan(fov_y * 0.5)
    let x = y / aspect
    let depth = far - near
    let z = -1 - 2 * (near / depth)
    let w = -2 * near * (far / depth)
    let m = mat4(vec4(x, 0, 0, 0), vec4(0, y, 0, 0), vec4(0, 0, z, -1), vec4(0, 0, w, 0))
    if x == 0 || !finite(m) { return none }
    some(m)
}

/** Increasing horizontal, vertical and -Z bounds, mapped to [-1, 1]. */
def ortho(left: float, right: float, bottom: float, top: float, near: float, far: float) -> Mat4? {
    let w = right - left
    let h = top - bottom
    let d = far - near
    if !(w > 0 && h > 0 && d > 0) || !finite(vec3(w, h, d)) { return none }
    let offset = vec4(-right / w - left / w, -top / h - bottom / h, -far / d - near / d, 1)
    let m = mat4(vec4(2 / w, 0, 0, 0), vec4(0, 2 / h, 0, 0), vec4(0, 0, -2 / d, 0), offset)
    if !finite(m) { return none }
    some(m)
}

/** Rebase an affine world transform in binary64, before projection or narrowing. */
def (m: Mat4) relative(origin: Vec3) -> Mat4 {
    m.c3.x -= origin.x
    m.c3.y -= origin.y
    m.c3.z -= origin.z
    m
}

def write_column(v: Vec4, dst: [f32], i: long) -> void {
    dst[i] = v.x as f32
    dst[i + 1] = v.y as f32
    dst[i + 2] = v.z as f32
    dst[i + 3] = v.w as f32
}

/** Write 16 column-major floats into existing storage. Offset counts floats. */
def (m: Mat4) write_f32(dst: [f32], offset = 0) -> void {
    assert offset >= 0 && offset <= dst.length - 16, "write_f32 needs 16 slots"
    write_column(m.c0, dst, offset)
    write_column(m.c1, dst, offset + 4)
    write_column(m.c2, dst, offset + 8)
    write_column(m.c3, dst, offset + 12)
}

/** Allocate a column-major copy, narrowing once per element. */
def (m: Mat4) to_f32() -> [f32] {
    let dst: [f32] = [0.0f; 16]
    m.write_f32(dst)
    dst
}
