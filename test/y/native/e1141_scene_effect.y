// expect-error: unsupported scene shader call; use std.shader or a top-level Y helper in this compilation unit
import std.shader as g;
// A spelling shared with an intrinsic does not bypass body checking.
def sin(x: f32) -> f32 { println(x); x }
def shade(p: g.Vec3, uv: g.Vec2, t: f32, s: g.Surface) -> g.Surface {
    if false { s.roughness = sin(t) }
    s
}
let source = gpu_surface(shade)
