// expect-error: gpu_sky requires a top-level function in this compilation unit
import std.shader as g;
def choose(fn: (g.Vec3, g.Vec3, g.Vec3, g.Vec3, f32) -> g.Vec3) -> str { gpu_sky(fn) }
