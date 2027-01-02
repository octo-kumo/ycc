// expect-error: shader.view requires a surface shader
// expect-error: cloud fields cannot depend on screen derivatives
import std.shader as g;
def view() -> g.Vec3 { g.view() }
def sky(ray: g.Vec3, sun: g.Vec3, light: g.Vec3, fill: g.Vec3, t: f32) -> g.Vec3 { view() }
let source = gpu_sky(sky)
def front(p: g.Vec2, t: f32, cover: f32) -> f32 { cover * g.dx(p.y) }
let field = gpu_cloud(front)
