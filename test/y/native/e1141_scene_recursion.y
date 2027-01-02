// expect-error: scene shaders cannot recurse
import std.shader as g;
def first(x: f32) -> f32 { second(x) }
def second(x: f32) -> f32 { first(x) }
def shade(p: g.Vec3, uv: g.Vec2, t: f32, s: g.Surface) -> g.Surface {
    s.roughness = first(t)
    s
}
let source = gpu_surface(shade)
