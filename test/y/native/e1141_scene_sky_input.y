// expect-error: shader.sky_parameters requires a sky shader
import std.shader as g;
def surface(p: g.Vec3, uv: g.Vec2, t: f32, s: g.Surface) -> g.Surface {
    s.glow = g.sky_parameters()
    s
}
let code = gpu_surface(surface)
