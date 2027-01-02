// Check the hooks without a device. No driver syntax in the input program.
import std.shader as g;

type Basis = value { u: g.Vec3, v: g.Vec3, pixel: g.Vec2 }

def basis(p: g.Vec3, uv: g.Vec2) -> Basis {
    let pixel = g.abs(g.dx(uv)) + g.abs(g.dy(uv))
    { pixel, u: g.dx(p), v: g.dy(p) }
}

def grain(p: g.Vec2) -> f32 {
    let q = g.fract(p.xyx() * g.vec3(0.21f, 0.13f, 0.14f))
    q += g.dot(q, q.yzx() + 0.5f)
    g.fract((q.x + q.y) * q.z)
}

def chart(p: g.Vec3, uv: g.Vec2, t: f32) -> g.Vec2 {
    (p - (g.vec3(uv, 0f) - t)).xz() + (1f - -t)
}

def paint(p: g.Vec3, uv: g.Vec2, t: f32, m: g.Surface) -> g.Surface {
    let f = basis(p, uv)
    let wide = f.pixel.x > 0.6f || g.fwidth(uv.y) > 0.5f
    if wide { return m }
    let fleck = grain(uv) + grain(chart(p, uv, t)) + g.lattice(uv).x
    if fleck < 0.1f { g.discard() }
    if g.coverage_only() { return m }
    g.opacity(g.cloud_cover(g.eye() * 0.1f))
    m.roughness = g.clamp(fleck, 0f, 1f)
    m.normal = g.normalize(m.normal + 0.1f * f.u - f.v * 0.01f)
    m.albedo *= g.mix(g.vec3(0.5f), g.vec3(1f), g.smoothstep(0f, 1f, fleck))
    m.normal.x += g.sin(t) * 1e-5f
    m.glow = g.sky() + g.sun_visibility(m.normal) * g.sunlight() * g.max(0f, g.dot(g.sun(), g.view()))
    m
}

def radiance(ray: g.Vec3, sun: g.Vec3, light: g.Vec3, fill: g.Vec3, t: f32) -> g.Vec3 {
    let haze = g.exp(-g.max(0f, ray.y)) * g.lattice(ray.xy()).z
    let power = g.dot(ray, sun) > 0f ? light : fill
    g.mix(power, fill, haze) + grain(ray.xz() + t) + g.sky_parameters()
}

def field(p: g.Vec2, t: f32, cover: f32) -> f32 {
    g.mix(cover, 1f, grain(p + t) * g.lattice(p).y)
}

// A copy or a different early result requires whole Surface values.
def restore(p: g.Vec3, uv: g.Vec2, t: f32, m: g.Surface) -> g.Surface {
    let saved = m
    m.glow = p
    if uv.x < t { return saved }
    m
}

def layers(p: g.Vec2, t: f32, cover: f32) -> f32 {
    let first = g.smoothstep(0.000f, 1.00f, p.x)
    let second = g.smoothstep(0f, 1f, first + p.y)
    if t < 1.23456789e-5f { return second }
    let third = g.smoothstep(0f, 1f, second + t)
    let fourth = g.smoothstep(0f, 1f, third + cover)
    g.smoothstep(0f, 1f, fourth)
}

def programs() { [gpu_surface(paint), gpu_sky(radiance), gpu_cloud(field)] }
let code = programs()
let surface = code[0]
assert surface == gpu_surface(paint)
assert surface.contains("void shade(") && surface.count("inout ") == 4
assert surface.count("fract(") == 2 && surface.contains(".xyx") && surface.contains(".yzx")
// Compact output must preserve the right operand's grouping and avoid a -- token.
assert surface.starts_with("#define X vec3\n#define V return\n") && surface.ends_with("#undef X\n#undef V\n")
assert surface.contains("V (a-(X(b,0.)-c)).xz+(1.- -c);")
assert surface.contains("dFdx(") && surface.contains("dFdy(") && surface.contains("fwidth(")
assert surface.contains("sceneSunVisibility(") && surface.contains("sceneSunlight()")
assert surface.contains("sceneView()") && surface.contains("sceneSun()") && surface.contains("sceneSky()")
assert surface.contains("sceneOpacity(sceneCloudCover(sceneEye()")
assert surface.contains("sceneCoverageOnly()")
assert surface.contains("discard;") && surface.contains("1e-5") && !surface.contains("1e-5f")
assert code[1].contains("vec3 sky(") && code[1].contains("exp(") && !code[1].contains("shade(")
assert code[1].contains("sceneSkyParameters()") && !surface.contains("sceneSkyParameters")
assert code[2].contains("float cloudFront(vec2 a,float b,float c)") && code[2].contains("C1(")
assert !code[2].contains("F1(") && !surface.contains("C1(")
for hook in code { assert hook.count("sceneLattice(") == 1 }

// The direct path preserves nested field updates and early returns.
assert !surface.contains("F0(") && surface.contains("{V;}")
assert surface.contains("e.x=e.x+sin(c)*1e-5;")
let copied = gpu_surface(restore)
assert copied.contains("S0 e=d;d.c=a;if(b.x<c){return e;}return d;")
assert copied.contains("F0(a,b,c,S0(d,e,f,g));d=h.a;e=h.b;f=h.c;g=h.d;")

// Group dependent declarations, never across a branch. Keep profitable
// aliases local to this hook, not the next shader in the same program.
let layered = gpu_cloud(layers)
assert layered == gpu_cloud(layers) && !code[2].contains("#define")
assert layered.starts_with("#define W smoothstep\nfloat cloudFront(vec2 a,float b,float c)")
assert layered.contains("float d=W(0.,1.,a.x),e=W(0.,1.,d+a.y);if(b<1.23456789e-5){return e;}float f=")
assert layered.count("W(") == 5 && layered.ends_with("#undef W\n")

// Pure vector math is ordinary Y, usable for host checks too.
let v = g.vec3(g.vec2(1f, 2f), 3f)
assert (4f - v).zyx() == v && v.xz().yx() == g.vec2(3f, 1f)
assert g.dot(v, v) == 14f && g.length(g.vec2(3f, 4f)) == 5f
assert g.mod(-1f, 3f) == 2f && g.smoothstep(0f, 1f, 0.5f) == 0.5f
let scale = 16777216f
let origin = g.lattice(g.vec2(0f))
assert origin * scale == g.vec4(0f, 130277f, 8104305f, 12881707f)
assert g.lattice(g.vec2(0.99f, 0.999f)) == origin
let cell = g.lattice(g.vec2(-0.01f, 4.3f))
assert cell * scale == g.vec4(3199603f, 825235f, 12978719f, 7879949f)
assert cell.y == g.lattice(g.vec2(0f, 4f)).x && cell.z == g.lattice(g.vec2(-1f, 5f)).x
assert cell.w == g.lattice(g.vec2(0f, 5f)).x
assert g.lattice(g.vec2(-8775443f, -1424544f)) * scale == g.vec4(11076211f, 6699505f, 15593550f, 48293f)
println("checked scene shaders")
