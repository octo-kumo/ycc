// Single-precision scene shader vocabulary. Ordinary vector arithmetic and
// math are also usable on the host. The raster compiler recognizes these
// resolved module calls, not unqualified identifiers in the user's code.
import std.math;

export {
    Vec2, Vec3, Vec4, Surface, vec2, vec3, vec4,
    xy, yx, xz, zx, yz, zy, xyz, xyx, yzx, zxy, xxy, yzz, zyx,
    dot, length, normalize, reflect, abs, sign, min, max, clamp,
    sin, cos, exp, pow, floor, fract, mod, mix, step, smoothstep, lattice,
    dx, dy, fwidth, discard, coverage_only, view, eye, opacity, sky, sun, sunlight, sun_visibility, cloud_cover, sky_parameters
};

type Vec2 = value { x: f32, y: f32 }
type Vec3 = value { x: f32, y: f32, z: f32 }
type Vec4 = value { x: f32, y: f32, z: f32, w: f32 }
/** Linear material inputs and outputs of gpu_surface. Normal is in world space. */
type Surface = value { albedo: Vec3, normal: Vec3, glow: Vec3, roughness: f32 }

def vec2(x: f32, y: f32) -> Vec2 { { x, y } }
def vec2(s: f32) -> Vec2 { { x: s, y: s } }
def vec3(x: f32, y: f32, z: f32) -> Vec3 { { x, y, z } }
def vec3(v: Vec2, z: f32) -> Vec3 { { x: v.x, y: v.y, z } }
def vec3(x: f32, v: Vec2) -> Vec3 { { x, y: v.x, z: v.y } }
def vec3(s: f32) -> Vec3 { { x: s, y: s, z: s } }
def vec4(x: f32, y: f32, z: f32, w: f32) -> Vec4 { { x, y, z, w } }
def vec4(v: Vec3, w: f32) -> Vec4 { { x: v.x, y: v.y, z: v.z, w } }
def vec4(a: Vec2, b: Vec2) -> Vec4 { { x: a.x, y: a.y, z: b.x, w: b.y } }
def vec4(s: f32) -> Vec4 { { x: s, y: s, z: s, w: s } }

def (v: Vec2) xy() -> Vec2 { v }
def (v: Vec2) yx() -> Vec2 { vec2(v.y, v.x) }
def (v: Vec2) xyx() -> Vec3 { vec3(v.x, v.y, v.x) }
def (v: Vec3) xy() -> Vec2 { vec2(v.x, v.y) }
def (v: Vec3) yx() -> Vec2 { vec2(v.y, v.x) }
def (v: Vec3) xz() -> Vec2 { vec2(v.x, v.z) }
def (v: Vec3) zx() -> Vec2 { vec2(v.z, v.x) }
def (v: Vec3) yz() -> Vec2 { vec2(v.y, v.z) }
def (v: Vec3) zy() -> Vec2 { vec2(v.z, v.y) }
def (v: Vec3) xyz() -> Vec3 { v }
def (v: Vec3) xyx() -> Vec3 { vec3(v.x, v.y, v.x) }
def (v: Vec3) yzx() -> Vec3 { vec3(v.y, v.z, v.x) }
def (v: Vec3) zxy() -> Vec3 { vec3(v.z, v.x, v.y) }
def (v: Vec3) xxy() -> Vec3 { vec3(v.x, v.x, v.y) }
def (v: Vec3) yzz() -> Vec3 { vec3(v.y, v.z, v.z) }
def (v: Vec3) zyx() -> Vec3 { vec3(v.z, v.y, v.x) }
def (v: Vec4) xy() -> Vec2 { vec2(v.x, v.y) }
def (v: Vec4) xyz() -> Vec3 { vec3(v.x, v.y, v.z) }

// Operators are componentwise; either scalar operand broadcasts.
def -(v: Vec2) -> Vec2 { vec2(-v.x, -v.y) }
def (a: Vec2) + (b: Vec2) -> Vec2 { vec2(a.x + b.x, a.y + b.y) }
def (a: Vec2) - (b: Vec2) -> Vec2 { vec2(a.x - b.x, a.y - b.y) }
def (a: Vec2) * (b: Vec2) -> Vec2 { vec2(a.x * b.x, a.y * b.y) }
def (a: Vec2) / (b: Vec2) -> Vec2 { vec2(a.x / b.x, a.y / b.y) }
def (v: Vec2) + (s: f32) -> Vec2 { v + vec2(s) }
def (v: Vec2) - (s: f32) -> Vec2 { v - vec2(s) }
def (v: Vec2) * (s: f32) -> Vec2 { v * vec2(s) }
def (v: Vec2) / (s: f32) -> Vec2 { v / vec2(s) }
def (s: f32) + (v: Vec2) -> Vec2 { v + s }
def (s: f32) - (v: Vec2) -> Vec2 { vec2(s) - v }
def (s: f32) * (v: Vec2) -> Vec2 { v * s }
def (s: f32) / (v: Vec2) -> Vec2 { vec2(s) / v }

def -(v: Vec3) -> Vec3 { vec3(-v.x, -v.y, -v.z) }
def (a: Vec3) + (b: Vec3) -> Vec3 { vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
def (a: Vec3) - (b: Vec3) -> Vec3 { vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
def (a: Vec3) * (b: Vec3) -> Vec3 { vec3(a.x * b.x, a.y * b.y, a.z * b.z) }
def (a: Vec3) / (b: Vec3) -> Vec3 { vec3(a.x / b.x, a.y / b.y, a.z / b.z) }
def (v: Vec3) + (s: f32) -> Vec3 { v + vec3(s) }
def (v: Vec3) - (s: f32) -> Vec3 { v - vec3(s) }
def (v: Vec3) * (s: f32) -> Vec3 { v * vec3(s) }
def (v: Vec3) / (s: f32) -> Vec3 { v / vec3(s) }
def (s: f32) + (v: Vec3) -> Vec3 { v + s }
def (s: f32) - (v: Vec3) -> Vec3 { vec3(s) - v }
def (s: f32) * (v: Vec3) -> Vec3 { v * s }
def (s: f32) / (v: Vec3) -> Vec3 { vec3(s) / v }

def -(v: Vec4) -> Vec4 { vec4(-v.x, -v.y, -v.z, -v.w) }
def (a: Vec4) + (b: Vec4) -> Vec4 { vec4(a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w) }
def (a: Vec4) - (b: Vec4) -> Vec4 { vec4(a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w) }
def (a: Vec4) * (b: Vec4) -> Vec4 { vec4(a.x * b.x, a.y * b.y, a.z * b.z, a.w * b.w) }
def (a: Vec4) / (b: Vec4) -> Vec4 { vec4(a.x / b.x, a.y / b.y, a.z / b.z, a.w / b.w) }
def (v: Vec4) + (s: f32) -> Vec4 { v + vec4(s) }
def (v: Vec4) - (s: f32) -> Vec4 { v - vec4(s) }
def (v: Vec4) * (s: f32) -> Vec4 { v * vec4(s) }
def (v: Vec4) / (s: f32) -> Vec4 { v / vec4(s) }
def (s: f32) + (v: Vec4) -> Vec4 { v + s }
def (s: f32) - (v: Vec4) -> Vec4 { vec4(s) - v }
def (s: f32) * (v: Vec4) -> Vec4 { v * s }
def (s: f32) / (v: Vec4) -> Vec4 { vec4(s) / v }

def (a: Vec2) dot(b: Vec2) -> f32 { a.x * b.x + a.y * b.y }
def (a: Vec3) dot(b: Vec3) -> f32 { a.x * b.x + a.y * b.y + a.z * b.z }
def (a: Vec4) dot(b: Vec4) -> f32 { a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w }
def (v: Vec2) length() -> f32 { sqrtf(v.dot(v)) }
def (v: Vec3) length() -> f32 { sqrtf(v.dot(v)) }
def (v: Vec4) length() -> f32 { sqrtf(v.dot(v)) }
def (v: Vec2) normalize() -> Vec2 { v / v.length() }
def (v: Vec3) normalize() -> Vec3 { v / v.length() }
def (v: Vec4) normalize() -> Vec4 { v / v.length() }
def (v: Vec2) reflect(n: Vec2) -> Vec2 { v - 2f * n.dot(v) * n }
def (v: Vec3) reflect(n: Vec3) -> Vec3 { v - 2f * n.dot(v) * n }

def abs(x: f32) -> f32 { x < 0f ? -x : x }
def abs(v: Vec2) -> Vec2 { vec2(abs(v.x), abs(v.y)) }
def abs(v: Vec3) -> Vec3 { vec3(abs(v.x), abs(v.y), abs(v.z)) }
def abs(v: Vec4) -> Vec4 { vec4(abs(v.x), abs(v.y), abs(v.z), abs(v.w)) }
def sign(x: f32) -> f32 { x < 0f ? -1f : x > 0f ? 1f : 0f }
def sign(v: Vec2) -> Vec2 { vec2(sign(v.x), sign(v.y)) }
def sign(v: Vec3) -> Vec3 { vec3(sign(v.x), sign(v.y), sign(v.z)) }
def min(a: f32, b: f32) -> f32 { a < b ? a : b }
def min(a: Vec2, b: Vec2) -> Vec2 { vec2(min(a.x, b.x), min(a.y, b.y)) }
def min(a: Vec3, b: Vec3) -> Vec3 { vec3(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)) }
def max(a: f32, b: f32) -> f32 { a > b ? a : b }
def max(a: Vec2, b: Vec2) -> Vec2 { vec2(max(a.x, b.x), max(a.y, b.y)) }
def max(a: Vec3, b: Vec3) -> Vec3 { vec3(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)) }
def clamp(x: f32, lo: f32, hi: f32) -> f32 { min(max(x, lo), hi) }
def clamp(v: Vec2, lo: f32, hi: f32) -> Vec2 { min(max(v, vec2(lo)), vec2(hi)) }
def clamp(v: Vec3, lo: f32, hi: f32) -> Vec3 { min(max(v, vec3(lo)), vec3(hi)) }

def sin(x: f32) -> f32 { math.sin(x) as f32 }
def cos(x: f32) -> f32 { math.cos(x) as f32 }
def exp(x: f32) -> f32 { math.exp(x) as f32 }
def pow(x: f32, y: f32) -> f32 { math.pow(x, y) as f32 }
def floor(x: f32) -> f32 { math.floor(x) as f32 }
def floor(v: Vec2) -> Vec2 { vec2(floor(v.x), floor(v.y)) }
def floor(v: Vec3) -> Vec3 { vec3(floor(v.x), floor(v.y), floor(v.z)) }
def fract(x: f32) -> f32 { x - floor(x) }
def fract(v: Vec2) -> Vec2 { v - floor(v) }
def fract(v: Vec3) -> Vec3 { v - floor(v) }

// Low 32-bit products, as in std.scene/lattice.glsl. Sign-extending a
// factor keeps the larger product in range without changing those bits.
def corner(cell: long) -> f32 {
    let h = cell & 0xffffffff
    h = ((h ^ (h >> 16)) * 0x7feb352d) & 0xffffffff
    h = (((h ^ (h >> 15)) as i32 as long) * 0x846ca68b) & 0xffffffff
    return ((h ^ (h >> 16)) >> 8) as f32 / 16777216f
}

/** Repeatable [0,1) values at floor(p) and offsets (1,0), (0,1), (1,1).
Use finite coordinates with integer parts in signed 32-bit range. */
def lattice(p: Vec2) -> Vec4 {
    let i = floor(p)
    let a = 0x9e3779b9
    let b = 0x6a09e667
    let cell = (i.x as long * a & 0xffffffff) + i.y as long * b
    vec4(corner(cell), corner(cell + a), corner(cell + b), corner(cell + a + b))
}

def mod(x: f32, y: f32) -> f32 { x - y * floor(x / y) }

def mix(a: f32, b: f32, t: f32) -> f32 { a * (1f - t) + b * t }
def mix(a: Vec2, b: Vec2, t: f32) -> Vec2 { a * (1f - t) + b * t }
def mix(a: Vec2, b: Vec2, t: Vec2) -> Vec2 { a * (1f - t) + b * t }
def mix(a: Vec3, b: Vec3, t: f32) -> Vec3 { a * (1f - t) + b * t }
def mix(a: Vec3, b: Vec3, t: Vec3) -> Vec3 { a * (1f - t) + b * t }
def mix(a: Vec4, b: Vec4, t: f32) -> Vec4 { a * (1f - t) + b * t }
def step(edge: f32, x: f32) -> f32 { x < edge ? 0f : 1f }
def smoothstep(lo: f32, hi: f32, x: f32) -> f32 {
    let t = clamp((x - lo) / (hi - lo), 0f, 1f)
    t * t * (3f - 2f * t)
}
def smoothstep(lo: Vec2, hi: Vec2, v: Vec2) -> Vec2 {
    let t = clamp((v - lo) / (hi - lo), 0f, 1f)
    t * t * (3f - 2f * t)
}
def smoothstep(lo: Vec3, hi: Vec3, v: Vec3) -> Vec3 {
    let t = clamp((v - lo) / (hi - lo), 0f, 1f)
    t * t * (3f - 2f * t)
}

// There is no host approximation for a fragment quad or the renderer's
// lighting state. Fail explicitly on accidental calls outside a shader.
def fragment_only() -> void {
    eprintln("std.shader operation requires a fragment shader")
    exit(1)
}
/** Screen-space derivatives. Evaluate before non-uniform branches. */
def dx(x: f32) -> f32 { fragment_only(); x }
def dx(v: Vec2) -> Vec2 { fragment_only(); v }
def dx(v: Vec3) -> Vec3 { fragment_only(); v }
def dx(v: Vec4) -> Vec4 { fragment_only(); v }
def dy(x: f32) -> f32 { fragment_only(); x }
def dy(v: Vec2) -> Vec2 { fragment_only(); v }
def dy(v: Vec3) -> Vec3 { fragment_only(); v }
def dy(v: Vec4) -> Vec4 { fragment_only(); v }
/** Sum of absolute horizontal and vertical derivatives. */
def fwidth(x: f32) -> f32 { fragment_only(); x }
def fwidth(v: Vec2) -> Vec2 { fragment_only(); v }
def fwidth(v: Vec3) -> Vec3 { fragment_only(); v }
def fwidth(v: Vec4) -> Vec4 { fragment_only(); v }
/** Drop the current surface fragment, including its depth write. */
def discard() -> void { fragment_only() }
/** True only while resolving a material's coverage before shading. Skip
colour work here, but always make the same discard decision as in the full pass. */
def coverage_only() -> bool { fragment_only(); false }
/** World direction toward the eye. Surface shaders only. */
def view() -> Vec3 { fragment_only(); vec3(0f) }
/** World-space vector to the eye, including distance. Surface shaders only. */
def eye() -> Vec3 { fragment_only(); vec3(0f) }
/** Set a multiplier on the material's alpha, clamped to 0..1. Use a transparent material for blending. */
def opacity(fraction: f32) -> void { fragment_only() }
/** Outdoor cloud coverage at the surface plus a world-space displacement, before attenuation. */
def cloud_cover(delta: Vec3) -> f32 { fragment_only(); 0f }
/** Three application values from world.sky_parameters. Sky shaders only. */
def sky_parameters() -> Vec3 { fragment_only(); vec3(0f) }
/** Linear sky fill including gain. Surface shaders only. */
def sky() -> Vec3 { fragment_only(); vec3(0f) }
/** World direction toward the sun. Surface shaders only. */
def sun() -> Vec3 { fragment_only(); vec3(0f) }
/** Linear sunlight including gain. Surface shaders only. */
def sunlight() -> Vec3 { fragment_only(); vec3(0f) }
/** Separate sun visibility query with a unit normal. Surface shaders only. */
def sun_visibility(normal: Vec3) -> f32 { fragment_only(); normal.x }
