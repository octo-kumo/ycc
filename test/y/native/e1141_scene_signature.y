// expect-error: gpu_surface expects (Vec3, Vec2, f32, Surface) -> Surface using std.shader values
// expect-error: gpu_sky expects (Vec3, Vec3, Vec3, Vec3, f32) -> Vec3 using std.shader values
// expect-error: gpu_cloud expects (Vec2, f32, f32) -> f32 using std.shader values
import std.shader as g;
// Widths alone do not specify which value to write back to the renderer.
type Wrong = value { normal: g.Vec3, albedo: g.Vec3, glow: g.Vec3, roughness: f32 }
def shade(p: g.Vec3, uv: g.Vec2, t: f32, s: Wrong) -> Wrong { s }
def sky(ray: g.Vec3, sun: g.Vec3, light: g.Vec3, ambient: g.Vec3, t: float) -> g.Vec3 { ray }
let a = gpu_surface(shade)
let b = gpu_sky(sky)
def bank(p: g.Vec2, t: f32, cover: f32) -> g.Vec2 { p }
let c = gpu_cloud(bank)
