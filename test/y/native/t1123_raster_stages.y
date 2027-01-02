// Shader reflection and linking do not require a device.
type V2 = value { x: f32, y: f32 }
type V3 = value { x: f32, y: f32, z: f32 }
type V4 = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { point: V3, uv: V2, alpha: f32 }
type Frame = value { offset: V2, tint: V4 }
type Link = value { position: V4, uv: V2, alpha: f32 }

def transform(v: Vertex, u: Frame) -> Link {
    let p = v.point
    let clip: V4 = { x: p.x + u.offset.x, y: p.y + u.offset.y, z: p.z, w: 1.0 }
    return { uv: v.uv, position: clip, alpha: clamp(v.alpha, 0f, 1f) }
}

def shade(v: Link, u: Frame, sample: (long, f32, f32) -> V4) -> V4 {
    let texel = sample(0, v.uv.x, v.uv.y)
    { x: texel.x * u.tint.x, y: texel.y * u.tint.y, z: texel.z * u.tint.z, w: texel.w * v.alpha }
}

let p = gpu_raster(transform, shade)
assert p.layout == [3, 2, 1] && p.vectors == 2 && p.samplers == 1
print(p.vertex, p.fragment)

def pass(v: Link) -> Link { v }
def coords(v: Link) -> V4 {
    let scale = v.alpha > 0.0f ? sqrtf(v.alpha) : 0.0f
    { x: v.position.x, y: v.position.y, z: scale, w: 1f }
}

def pipeline() {
    gpu_raster(pass, coords)
}
let simple = pipeline()
assert simple.layout == [4, 2, 1] && simple.vectors == 0 && simple.samplers == 0
assert simple.fragment.contains("gl_FragCoord") && simple.fragment.contains("sqrt(")
assert !simple.fragment.contains("uniform")

// Slot order is independent of expression order. Coordinate literals and
// negation lower to GLSL floats, not host integers or suffixed Y tokens.
def combine(v: Link, fetch: (long, f32, f32) -> V4) -> V4 {
    let a = fetch(1, -v.uv.x, 0f)
    let b = fetch(0, v.uv.x, v.uv.y)
    let light = a.x > b.x
    light ? a : b
}
let pair = gpu_raster(pass, combine)
assert pair.samplers == 2 && pair.vectors == 0
assert pair.fragment.contains("texture(u_texture1, vec2((-arg0.f1.x), 0.0))")
assert pair.fragment.contains("bool local2 = (local0.x > local1.x);")
assert pair.fragment.contains("vec4 result = (local2 ? local0 : local1);")
