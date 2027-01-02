// Independent depth test and write controls, including the borrowed depth revision.
import std.gfx;
import std.img;
import std.color;

type XY = value { x: f32, y: f32 }
type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { xy: XY }
type Varying = value { position: Four }
type Frame = value { z: f32, tint: Four }
def vertex(v: Vertex, f: Frame) -> Varying {
    { position: { x: v.xy.x, y: v.xy.y, z: f.z, w: 1f } }
}
def pixel(v: Varying, f: Frame) -> Four { f.tint }

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let target = try d.render_target(9, 9, sample_depth: true)
    defer target.close()
    let depth = try target.depth_view()
    let program = gpu_raster(vertex, pixel)
    let tri = try d.mesh([-1f, -1f, 3f, -1f, -1f, 3f], [0, 1, 2], program.layout)
    defer tri.close()
    let solid = try d.raster(program)
    defer solid.close()
    let glass = try d.raster(program, blend: true, write_depth: false)
    defer glass.close()
    let overlay = try d.pipeline(program.vertex, program.fragment, program.layout, write_depth: false)
    defer overlay.close()
    assert solid.depth && solid.write_depth && !solid.blend
    assert glass.depth && !glass.write_depth && glass.blend
    let blue: [f32] = [0, 0, 0, 0, 0, 0, 1, 1]
    let green: [f32] = [-0.5, 0, 0, 0, 0, 1, 0, 0.5]
    let red: [f32] = [0.5, 0, 0, 0, 1, 0, 0, 0.5]
    try target.draw(solid, tri, blue)
    let opaque = depth.revision
    let first = target.revision
    try target.draw(glass, tri, red)
    assert (try target.capture()).pixel(4, 4) == 0xff0000ff
    try target.draw(glass, tri, green)
    // Between green and blue. A stray depth write would reject this red.
    red[0] = -0.25f
    try target.draw(glass, tri, red)
    let c = (try target.capture()).pixel(4, 4)
    assert abs(color.red(c) - 128) <= 1 && abs(color.green(c) - 64) <= 1
    assert abs(color.blue(c) - 64) <= 1 && color.alpha(c) == 255
    assert depth.revision == opaque && target.revision > first
    try target.draw(overlay, tri, green)
    assert depth.revision == opaque && color.green((try target.capture()).pixel(4, 4)) == 255
    // Restore writes on the next solid draw and on a clear after glass.
    try target.draw(solid, tri, red)
    assert depth.revision > opaque
    red[0] = -0.125f
    try target.draw(glass, tri, red)
    assert abs(color.alpha((try target.capture()).pixel(4, 4)) - 128) <= 1
    try target.clear()
    try target.draw(solid, tri, blue)
    assert (try target.capture()).pixel(4, 4) == 0xff0000ff
    println(d.backend, ": depth-tested blending without depth writes")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
