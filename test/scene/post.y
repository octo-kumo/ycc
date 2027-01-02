// Headless GLES and Vulkan: spatial edge reconstruction, shared camera
// optics and ownership of post targets. Only diagnostics read pixels.
import std.scene;
import std.spatial as s;
import std.gfx;
import std.img;
import std.color;
import std.math;

def error_squared(a: img.Image, b: img.Image) -> long {
    let sum = 0
    for y in 0..a.h {
        for x in 0..a.w {
            let delta = color.red(a.pixel(x, y)) - color.red(b.pixel(x, y))
            sum += delta * delta
        }
    }
    sum
}

// Long stairs leave more than one partially covered pixel on either
// side of a step. Exercise multiple slopes, including a nearly flat one.
def stairs(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    let camera = w.add(new scene.Camera(fov: s.deg(90)))
    camera.position.z = 1
    let ink = new scene.Material(unlit: true)
    for i in 0..4 {
        let line = w.mesh(scene.plane(1.82, 0.123), ink)
        line.position.y = i as float * 0.5 - 0.746
        line.euler.z = [0.048, -0.107, 0.146, -0.19][i]
    }
    let raw = try r.capture(camera, 128, 128)
    let reference = (try r.capture(camera, 512, 512)).resize(256, 256).resize(128, 128)
    camera.camera.antialias = true
    let smooth = try r.capture(camera, 128, 128)
    let before = error_squared(raw, reference)
    let after = error_squared(smooth, reference)
    println(r.device.backend, ": shallow stairs squared error ", before, " -> ", after)
    assert after * 3 < before
}

def highlights(d: gfx.Device) -> Result<void, gfx.Error> {
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    w.background = 0x80000000
    let lens = new scene.Camera(fov: s.deg(90), bloom: 1.0)
    let camera = w.add(lens)
    camera.position.z = 1
    let lamp = new scene.Material(color: 0xffff6208, emission: 2.5)
    w.mesh(scene.plane(0.32, 0.32), lamp)
    let v = try r.view(camera, 97, 65)
    defer v.close()
    let draws = d.draws
    let reads = d.readbacks
    let copies = d.copies
    let live = try v.live()
    assert d.live_targets == 5 && d.draws == draws + 5 && d.readbacks == reads && d.copies == copies
    let lit = try v.capture()
    let halo = lit.pixel(54, 32)
    assert color.red(halo) > color.green(halo) && color.green(halo) > color.blue(halo)
    assert color.red(halo) > color.red(lit.pixel(60, 32)) && color.red(lit.pixel(60, 32)) > 0
    assert lit.pixel(80, 32) == w.background && color.alpha(halo) == 128
    assert color.red(lit.pixel(53, 32)) > 235 && color.red(halo) < 80
    println(d.backend, ": halo RGB ", color.red(halo), ",", color.green(halo), ",", color.blue(halo),
        "; red at 12px ", color.red(lit.pixel(60, 32)))
    let revision = live.revision
    for invalid in [-0.01, 1.01, math.inf, math.nan] {
        lens.bloom = invalid
        assert v.dirty()
        if let { error: e } = v.update() { assert e.code == "optics" } else { assert false }
        assert live.revision == revision
    }
    lens.bloom = 1
    assert !(try v.update())
    let other = try r.view(camera, 47, 31)
    assert try other.update()
    let allocations = d.allocations
    let readbacks = d.readbacks
    for i in 0..8 {
        lens.bloom -= 0.1
        assert v.dirty() && other.dirty() && (try v.update()) && !v.dirty() && other.dirty()
        assert (try other.update()) && !(try other.update())
    }
    assert d.allocations == allocations && d.live_targets == 9 && d.readbacks == readbacks && d.copies == copies
    let dim = (try v.capture()).pixel(54, 32)
    assert color.red(dim) > 0 && color.red(dim) < color.red(halo)
    try other.resize(1, 1)
    assert color.red((try other.capture()).pixel(0, 0)) > 235
    try other.resize(1, 7)
    assert color.red((try other.capture()).pixel(0, 2)) > 0
    other.close()
    assert d.live_targets == 5
    lens.antialias = true
    lens.bloom = 0
    assert (try v.update()) && d.live_targets == 3
    lens.antialias = false
    let raw = try v.capture()
    assert raw.pixel(54, 32) == w.background && d.live_targets == 2
    lens.bloom = 1
    let target = try d.render_target(97, 65, sample_depth: true)
    defer target.close()
    try r.render_into(camera, target)
    assert d.copies == copies + 1 && (try target.capture()).px == lit.px
    // Sample the retained geometry depth: the lamp, not the post triangle.
    let probe = new scene.World(daylight: false)
    let eye = probe.add(new scene.Camera(fov: s.deg(90)))
    eye.position.z = 1
    probe.mesh(scene.plane(3, 2), new scene.Material(unlit: true, texture: try target.depth_view()))
    let z = try r.capture(eye, 97, 65)
    assert abs(color.red(z.pixel(48, 32)) - 242) <= 1 && color.red(z.pixel(54, 32)) == 255
    lamp.unlit = true
    lamp.color = 0x00ffffff
    let hidden = try v.capture()
    assert hidden.pixel(48, 32) == lamp.color && hidden.pixel(54, 32) == w.background
    lamp.color = 0xff888888
    assert (try v.capture()).pixel(54, 32) == w.background
    r.close()
    assert live.closed && d.live_targets == 1 && !target.closed
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let lens = new scene.Camera(fov: s.deg(90))
    assert lens.bloom == 0
    let camera = w.add(lens)
    camera.position.z = 1
    let paint = new scene.Material(unlit: true)
    let slat = w.mesh(scene.plane(1.65, 0.025), paint)
    slat.euler.z = 0.31
    let line = w.mesh(scene.plane(4, 1.0 / 64), paint)
    line.position.y = 47.5 / 64
    let v = try r.view(camera, 128, 128)
    defer v.close()
    let live = try v.live()
    assert d.allocations == 2 && d.draws == 2 && !d.copies && !d.readbacks
    let raw = try live.capture()
    // Two exact 2:1 reductions give a 16-sample reference for thin edges.
    let reference = (try r.capture(camera, 512, 512)).resize(256, 256).resize(128, 128)
    let before = d.draws
    lens.antialias = true
    assert v.dirty() && (try v.update()) && !(try v.update())
    assert d.draws == before + 3 && !d.copies && d.readbacks == 2 && d.live_targets == 3
    let aa = try v.capture()
    let raw_error = error_squared(raw, reference)
    let aa_error = error_squared(aa, reference)
    assert aa_error * 4 < raw_error * 3
    // A spatial blur would erase or bleed this one-pixel straight stroke.
    for x in 0..128 {
        assert aa.pixel(x, 16) == 0xffffffff && aa.pixel(x, 15) == 0xff000000 && aa.pixel(x, 17) == 0xff000000
    }
    let still = try v.snapshot()
    defer still.close()
    slat.position.y += 0.25 / 64
    let moved = try v.capture()
    lens.antialias = false
    let stepped = try v.capture()
    assert error_squared(aa, moved) < error_squared(raw, stepped)
    assert d.live_targets == 3 && !v.dirty()
    slat.position.y = 0
    lens.antialias = true
    let target = try d.render_target(128, 128, sample_depth: true)
    defer target.close()
    let depth = try target.depth_view()
    let old_depth = depth.revision
    try r.render_into(camera, target)
    assert depth.revision > old_depth && (try target.capture()).px == aa.px
    assert (try r.capture(camera, 128, 128)).px == aa.px
    let last = target.revision
    for source in [target, depth] {
        paint.texture = some(source)
        if let { error: e } = r.render_into(camera, target) { assert e.code == "feedback" } else { assert false }
        assert target.revision == last
    }
    let previous = live.revision
    paint.texture = some(live)
    if let { error: e } = v.update() { assert e.code == "feedback" } else { assert false }
    assert live.revision == previous
    paint.texture = none

    // Alternate view sizes without reallocating the shared shader's inputs.
    let other = try r.view(camera, 63, 49)
    try v.resize(79, 51)
    assert (try v.update()) && (try other.update()) && live.w == 79 && live.h == 51
    let allocations = d.allocations
    for i in 0..3 {
        lens.vignette += 0.05
        assert v.dirty() && other.dirty() && (try v.update()) && !v.dirty() && other.dirty()
        assert try other.update()
    }
    assert d.allocations == allocations
    let count = d.live_targets
    other.close()
    assert d.live_targets == count - 2
    let revision = live.revision
    lens.saturation = -0.1
    assert v.dirty() && v.update() is Err<gfx.Error> && live.revision == revision
    lens.saturation = 1
    assert !v.dirty()
    lens.antialias = false
    w.background = 0x80c08040
    slat.visible = false
    line.visible = false
    let graded = try v.capture()
    assert graded.pixel(39, 25) == w.background && color.alpha(graded.pixel(0, 0)) == 128
    assert color.red(graded.pixel(0, 0)) < 175
    lens.saturation = 0
    assert v.dirty()
    let gray = (try v.capture()).pixel(39, 25)
    assert color.red(gray) == color.blue(gray) && color.green(gray) == color.red(gray)
    lens.contrast = 0
    assert v.dirty() && abs(color.red((try v.capture()).pixel(39, 25)) - 128) <= 1
    w.mesh(scene.plane(1, 1), new scene.Material(emission: 1.0))
    lens.contrast = 1
    assert color.red((try v.capture()).pixel(39, 25)) > 180
    v.exposure = 0
    assert v.dirty() && (try v.capture()).pixel(39, 25) == 0xff000000
    try stairs(r)
    r.close()
    assert live.closed && !still.closed && !target.closed && d.live_targets == 2
    assert (try still.capture()).px == aa.px
    still.close()
    target.close()
    assert !d.live_targets
    println(d.driver, ": thin-edge squared error ", raw_error, " -> ", aa_error)
    try highlights(d)
    assert !d.live_targets
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
