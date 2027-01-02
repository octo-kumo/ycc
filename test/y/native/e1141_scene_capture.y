// expect-error: scene shader cannot capture 'brightness'; pass values as arguments
import std.shader as g;
let brightness = 0.5f
def tint(v: g.Vec3) -> g.Vec3 { v * brightness }
def sky(ray: g.Vec3, sun: g.Vec3, light: g.Vec3, fill: g.Vec3, t: f32) -> g.Vec3 { tint(fill) }
let source = gpu_sky(sky)
