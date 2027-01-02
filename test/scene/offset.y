// Check depth bias, exact depth replay and face culling across pipeline switches.
import std.gfx;
import std.img;
import std.math;
import std.syslib as dl;

type XY = value { x: f32, y: f32 }
type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { xy: XY, z: f32 }
type Varying = value { position: Four }
type Frame = value { tint: Four }
def vertex(v: Vertex) -> Varying { { position: { x: v.xy.x, y: v.xy.y, z: v.z, w: 1f } } }
def pixel(v: Varying, f: Frame) -> Four { f.tint }

// A same-context producer may draw immediately after either submission path.
def check_gl(d: gfx.Device, units: f32) -> void {
    if target.os != "linux" || d.backend != "gles" { return; }
    let enabled = dl.sym("libGLESv2.so.2", "glIsEnabled")
    assert enabled && !(dl.call1(enabled, 0x8037) & 255) // POLYGON_OFFSET_FILL
    assert !(dl.call1(enabled, 0x0b44) & 255) // CULL_FACE
    let get = dl.sym("libGLESv2.so.2", "glGetFloatv")
    assert get
    let out: [f32; 1] = [1f]
    dl.call2(get, 0x8038, ptr_addr(&out[0]))
    assert out[0] == 0f // factor
    dl.call2(get, 0x2a00, ptr_addr(&out[0]))
    assert out[0] == units
    dl.call2(get, 0x0b74, ptr_addr(&out[0])) // DEPTH_FUNC
    assert out[0] == 0x0201 as f32 // LESS
}

def exercise() -> Result<void, gfx.Error> {
    let a = try gfx.open()
    defer a.close()
    let b = try gfx.open(backend: a.backend)
    defer b.close()
    let program = gpu_raster(vertex, pixel)
    for units in [math.nan, math.inf, -math.inf, 1e50, -1e-80] {
        if let { error: e } = a.raster(program, depth_bias: units) { assert e.code == "usage" }
        else { assert false }
    }
    assert a.raster(program, depth: false, depth_bias: 1.0) is Err<gfx.Error>
    if let { error: e } = a.raster(program, depth: false, depth_equal: true) { assert e.code == "usage" }
    else { assert false }
    let pre = try a.raster(program, depth_bias: 1.0)
    defer pre.close()
    let plain = try a.raster(program)
    defer plain.close()
    let equal = try a.raster(program, depth_equal: true)
    defer equal.close()
    let replay = try a.pipeline(program.vertex, program.fragment, program.layout, write_depth: false, depth_equal: true)
    defer replay.close()
    assert !plain.depth_equal && equal.depth_equal && equal.write_depth && replay.depth_equal && !replay.write_depth
    let overlay = try a.pipeline(program.vertex, program.fragment, program.layout, write_depth: false, depth_bias: -8.25)
    defer overlay.close()
    let other = try b.raster(program, depth_bias: -8.0)
    defer other.close()
    let normal = try b.raster(program, depth_bias: -0.0)
    defer normal.close()
    let t = try a.render_target(9, 9, sample_depth: true)
    defer t.close()
    let z = try t.depth_view()
    let u = try b.render_target(9, 9)
    defer u.close()
    let vertices: [f32] = [-1, -1, 0, 3, -1, 0, -1, 3, 0]
    let m = try a.mesh(vertices, [0, 1, 2], program.layout)
    defer m.close()
    let n = try b.mesh(vertices, [0, 1, 2], program.layout)
    defer n.close()
    let xy: [f32] = [-1, -1, 3, -1, -1, 3]
    let points = try a.mesh(xy, [0, 1, 2], [2])
    defer points.close()
    let copies = try a.instances([1])
    defer copies.close()
    let red: [f32] = [1, 0, 0, 1]
    let green: [f32] = [0, 1, 0, 1]
    let blue: [f32] = [0, 0, 1, 1]

    // Switch devices before either queue drains. Reuse the same program with
    // both attribute splits. Green must replace red, but blue must lose a tie.
    try copies.update([0f])
    try t.draw_instanced(pre, points, copies, red)
    check_gl(a, 1f)
    try u.draw(other, n, red)
    check_gl(b, -8f)
    try t.draw(plain, m, green)
    try u.draw(normal, n, blue)
    try t.draw_instanced(plain, points, copies, blue)
    assert !a.readbacks && !b.readbacks
    assert (try t.capture()).pixel(4, 4) == 0xff00ff00
    assert (try u.capture()).pixel(4, 4) == 0xffff0000

    // A negative read-only bias passes the comparison without moving stored depth.
    let revision = z.revision
    try t.draw(overlay, m, blue)
    check_gl(a, -8.25f)
    assert z.revision == revision
    try t.draw(plain, m, red)
    assert (try t.capture()).pixel(4, 4) == 0xff0000ff

    // Both submission paths accept an exact match at Z = 0. Only the
    // writable pipeline should advance the borrowed depth revision.
    revision = z.revision
    try t.draw(equal, m, green)
    check_gl(a, -8.25f)
    assert z.revision > revision && (try t.capture()).pixel(4, 4) == 0xff00ff00
    let stored = z.revision
    try t.draw_instanced(replay, points, copies, red)
    check_gl(a, -8.25f)
    try copies.update([-0.5f, 0.5f])
    try t.draw_instanced(replay, points, copies, blue)
    assert z.revision == stored && (try t.capture()).pixel(4, 4) == 0xffff0000

    // Restore strict LESS: a tie loses, but a nearer fragment wins.
    try t.draw(plain, m, green)
    assert (try t.capture()).pixel(4, 4) == 0xffff0000
    try t.draw_instanced(plain, points, copies, blue)
    assert (try t.capture()).pixel(4, 4) == 0xff0000ff

    let cull = try a.raster(program, cull_back: true)
    defer cull.close()
    let flat = try a.pipeline(program.vertex, program.fragment, program.layout, depth: false, cull_back: true)
    defer flat.close()
    assert cull.cull_back && flat.cull_back && !plain.cull_back && !replay.cull_back
    let back = try a.mesh(vertices, [0, 2, 1], program.layout)
    defer back.close()
    let back_points = try a.mesh(xy, [0, 2, 1], [2])
    defer back_points.close()

    // Neither clockwise instance may write depth. The front at Z = 0
    // must win, then a two-sided EQUAL draw with reversed indices must pass.
    try t.clear()
    try t.draw_instanced(cull, back_points, copies, red)
    check_gl(a, -8.25f)
    try t.draw(cull, m, green)
    check_gl(a, -8.25f)
    assert (try t.capture()).pixel(4, 4) == 0xff00ff00
    try t.draw(equal, back, blue)
    assert (try t.capture()).pixel(4, 4) == 0xff0000ff

    // Front instances write the nearer depth. Replay it from the back.
    try t.draw_instanced(cull, points, copies, green)
    try t.draw_instanced(replay, back_points, copies, red)
    assert (try t.capture()).pixel(4, 4) == 0xffff0000

    // A same-context producer may have changed either face selector.
    if target.os == "linux" && a.backend == "gles" {
        let front = dl.sym("libGLESv2.so.2", "glFrontFace")
        let mode = dl.sym("libGLESv2.so.2", "glCullFace")
        assert front && mode
        dl.call1(front, 0x0900) // CW
        dl.call1(mode, 0x0408) // FRONT_AND_BACK
    }
    // Depth disabled: a farther front wins, its reversed copy does not.
    try t.draw(flat, m, green)
    try t.draw(flat, back, blue)
    check_gl(a, -8.25f)
    assert (try t.capture()).pixel(4, 4) == 0xff00ff00

    if target.os == "linux" && a.backend == "gles" {
        // A pending driver error makes the cached batch bind fail mid-submit.
        let enable = dl.sym("libGLESv2.so.2", "glEnable")
        assert enable
        for pipeline in [pre, replay, cull] {
            dl.call1(enable, 0) // INVALID_ENUM
            assert t.draw_instanced(pipeline, back_points, copies, red) is Err<gfx.Error>
            check_gl(a, 1f)
        }
    }

    // Neither sign can pull geometry back through a clip plane.
    try t.clear(0xff010203)
    try copies.update([-1.0000001f])
    try t.draw_instanced(pre, points, copies, red)
    try copies.update([1.0000005f])
    try t.draw_instanced(overlay, points, copies, blue)
    assert (try t.capture()).pixel(4, 4) == 0xff010203
    println(a.backend, " ", a.driver, ": constant depth bias, equal-depth replay and face culling ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
