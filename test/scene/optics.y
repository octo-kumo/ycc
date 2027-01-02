// Real depth, large rebased coordinates, two renderers. Keep geometry and
// material colours simple enough to measure each effect independently.
import std.scene;
import std.spatial as s;
import std.gfx;
import std.img;
import std.color as clr;
import std.math;

def shafts(d: gfx.Device) -> Result<void, gfx.Error> {
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let at = s.vec3(1e9, -1e9, 1e9)
    w.shadow_center = at
    w.shadow_span = 10
    w.shadow_map = 384
    w.sun = s.vec3(0, 1, 0)
    w.sun_color = 0xffff8833
    w.sunlight = 3
    w.indirect = 0
    let lens = new scene.Camera(fov: s.deg(50), shafts: 1)
    let c = w.add(lens)
    c.position = at + s.vec3(0, 0, 4)
    let wall = w.mesh(scene.plane(6, 6), new scene.Material(0x96000000, unlit: true))
    wall.position = at
    // Above the top of the frame. The central ray through the air is in
    // deep shade while the oblique rays leave it partway to the back wall.
    let roof = w.mesh(scene.box(0.72, 0.21, 5.1))
    roof.position = at + s.vec3(0, 3, 2)
    let v = try r.view(c, 193, 161)
    defer v.close()
    assert (try v.update()) && !(try v.update()) && !d.readbacks && !d.copies && d.live_targets == 5
    let shade = try v.capture()
    let center = shade.pixel(96, 80)
    let beam = shade.pixel(176, 80)
    assert clr.red(center) < 3 && clr.red(beam) > 66
    assert clr.alpha(beam) == 150 && clr.red(beam) > clr.green(beam) && clr.green(beam) > clr.blue(beam)
    roof.visible = false
    assert v.dirty()
    let open = clr.red((try v.capture()).pixel(96, 80))
    assert open > clr.red(beam)
    wall.position = at + s.vec3(0, 0, 3.75)
    let stopped = clr.red((try v.capture()).pixel(96, 80))
    assert stopped < open / 2
    wall.position = at
    roof.visible = true
    for sampled in [true, false] {
        let t = try d.render_target(193, 161, sample_depth: sampled)
        let copies = d.copies
        try r.render_into(c, t)
        assert d.copies == copies + 1 && (try t.capture()).px == shade.px
        t.close()
    }
    let other = try r.view(c, 97, 53)
    assert try other.update()
    let allocations = d.allocations
    let reads = d.readbacks
    for i in 0..5 {
        lens.shafts -= 0.1
        assert v.dirty() && other.dirty() && (try other.update()) && (try v.update())
        assert !v.dirty() && !other.dirty()
    }
    assert d.allocations == allocations && d.readbacks == reads
    other.close()
    lens.exposure = 0
    assert v.dirty() && (try v.capture()).pixel(176, 80) == center
    lens.exposure = 1
    w.shadows = false
    assert (try v.capture()).pixel(176, 80) == center
    w.shadows = true
    try v.resize(1, 1)
    assert (try v.capture()).pixel(0, 0) == center
    try v.resize(1, 19)
    assert (try v.capture()).pixel(0, 9) == center
    println(d.backend, ": shaft red covered / partly open / open / stopped at eye: ", clr.red(center), "/", clr.red(beam), "/", open, "/", stopped)
}

def contact(d: gfx.Device) -> Result<void, gfx.Error> {
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let lens = new scene.Camera(antialias: true)
    let cam = w.add(lens)
    cam.position.z = 4
    let paper = new scene.Material(0xffaaaaaa, unlit: true)
    w.mesh(scene.plane(6, 6), paper)
    let ledge = w.mesh(scene.box(0.68, 1, 0.4), paper)
    ledge.position.z = 0.2
    let v = try r.view(cam, 257, 257)
    defer v.close()
    let base = try v.capture()
    assert clr.red(base.pixel(153, 128)) == 170 && d.live_targets == 3
    // Both variants can share the same targets. Switching a shared lens
    // must invalidate its consumers even without changes to the world.
    assert r.post!.rgba && !r.post!.rgb && !lens.opaque_output
    lens.post(opaque_output: true)
    assert v.dirty() && (try v.update()) && r.post!.rgb
    let allocated = d.allocations
    for opaque in [false, true, false] {
        lens.opaque_output = opaque
        assert (try v.update()) && !(try v.update())
    }
    assert d.allocations == allocated && d.live_targets == 3
    // Enabling depth later must also upgrade an existing colour-only slot.
    assert lens.post(occlusion: 1.0, occlusion_radius: 0.65) == lens && lens.antialias && v.dirty()
    let shaded = try v.capture()
    let dark = clr.red(shaded.pixel(153, 128))
    assert dark < 158 && d.live_targets == 4
    assert shaded.pixel(190, 128) == base.pixel(190, 128) && shaded.pixel(128, 128) == base.pixel(128, 128)
    // A silhouette wholly lost in mist must not reappear as a dark edge.
    paper.unlit = false
    w.fog_color = 0xffafcadb
    w.fog_density = 9
    let mist = try v.capture()
    assert mist.pixel(153, 128) == w.fog_color && mist.pixel(128, 128) == w.fog_color
    w.fog_density = 0
    paper.unlit = true
    lens.occlusion_radius = 0.008
    assert v.dirty() && (try v.capture()).px == base.px
    lens.occlusion_radius = 0.65
    ledge.visible = false
    assert (try v.capture()).px == base.px
    lens.occlusion = 0
    assert (try v.update()) && d.live_targets == 3
    lens.antialias = false
    assert (try v.update()) && d.live_targets == 2
    println(d.backend, ": contact red 170 -> ", dark)
}

def focus(d: gfx.Device) -> Result<void, gfx.Error> {
    let r = try scene.renderer(d)
    defer r.close()
    let stripe = img.create(2, 1)
    stripe.fill(0xff000000)
    stripe.set_pixel(1, 0, 0xffffffff)
    let pattern = try d.texture(stripe)
    defer pattern.close()
    let w = new scene.World(daylight: false)
    let lens = new scene.Camera(focus: 4)
    let cam = w.add(lens)
    cam.position.z = 4
    let chart = new scene.Material(unlit: true, texture: pattern)
    w.mesh(scene.plane(6, 6), chart)
    let card = w.mesh(scene.plane(1, 0.68), chart)
    card.position = s.vec3(0, -0.65, 2)
    let v = try r.view(cam, 256, 256)
    defer v.close()
    let base = try v.capture()
    lens.defocus = 1
    let far = try v.capture()
    assert far.pixel(127, 64) == base.pixel(127, 64) && far.pixel(128, 64) == base.pixel(128, 64)
    assert clr.red(far.pixel(127, 190)) > 30 && clr.red(far.pixel(128, 190)) < 220
    lens.focus = 2
    assert v.dirty()
    let near = try v.capture()
    assert near.pixel(127, 190) == base.pixel(127, 190) && near.pixel(128, 190) == base.pixel(128, 190)
    assert clr.red(near.pixel(127, 64)) > 30 && clr.red(near.pixel(128, 64)) < 220
    lens.focus_range = 2.1
    assert v.dirty() && (try v.capture()).px == base.px
    let revision = v.texture.revision
    def rejected(code: str) -> void {
        assert v.dirty()
        if let { error: e } = v.update() { assert e.code == code } else { assert false }
        assert v.texture.revision == revision
    }
    for invalid in [math.inf, math.nan, -1.0] {
        lens.focus = invalid; rejected("optics"); lens.focus = 2
        lens.focus_range = invalid; rejected("optics"); lens.focus_range = 2.1
        lens.occlusion_radius = invalid; rejected("optics"); lens.occlusion_radius = 0.5
        lens.exposure = invalid; rejected("exposure"); lens.exposure = 1
    }
    for invalid in [1.001, math.nan, -0.01] {
        lens.defocus = invalid; rejected("optics"); lens.defocus = 1
        lens.adaptation = invalid; rejected("optics"); lens.adaptation = 0
        w.cloud_shadows = invalid; rejected("shadow"); w.cloud_shadows = 0
        lens.occlusion = invalid; rejected("optics"); lens.occlusion = 0
        lens.shafts = invalid; rejected("optics"); lens.shafts = 0
        w.sun_softness = invalid; rejected("shadow"); w.sun_softness = 0
    }
    assert !v.dirty()
}

// The patch never changes; only the brightness *around* it does.
def adaptation(d: gfx.Device) -> Result<void, gfx.Error> {
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let cam = w.add(new scene.Camera())
    cam.position.z = 1
    w.mesh(scene.plane(0.2, 0.2), new scene.Material(0xff808080, unlit: true))
    let view = try r.view(cam, 65, 65)
    defer view.close()
    def level() -> Result<long, gfx.Error> { clr.red((try view.capture()).pixel(32, 32)) }
    assert (try level()) == 128
    cam.camera.post(adaptation: 1.0)
    let reads = d.readbacks
    assert view.dirty() && (try view.update()) && !(try view.update()) && d.readbacks == reads
    let dark = try level()
    assert dark > 150
    let allocations = d.allocations
    w.background = 0xffeeeeee
    w.time = 0.1
    let entering = try level()
    w.time = 2
    let light = try level()
    assert dark > entering && entering > light && light < 110 && d.allocations == allocations
    w.background = 0xff000000
    w.time = 2.1
    let other = try r.view(cam, 65, 65)
    defer other.close()
    assert clr.red((try other.capture()).pixel(32, 32)) == dark
    assert clr.red((try r.capture(cam, 65, 65)).pixel(32, 32)) == dark
    let leaving = try level()
    assert leaving > light && leaving < dark && leaving - light < dark - entering
    w.time = 8
    assert (try level()) == dark
    w.background = 0xffeeeeee
    assert (try level()) == light
    cam.camera.adaptation = 0
    assert (try level()) == 128
    println(d.backend, ": meter dark / entering light / light / leaving: ", dark, "/", entering, "/", light, "/", leaving)
}

def run() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    try shafts(d)
    assert !d.live_targets
    try contact(d)
    try focus(d)
    try adaptation(d)
    assert !d.live_targets
    println(d.driver, ": lens and atmospheric depth ok")
}
if let { error: e } = run() { eprintln(e.code, ": ", e.message); exit(1) }
