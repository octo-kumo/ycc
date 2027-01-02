// Real headless GLES and Vulkan. No readback during rendering itself.
import std.scene;
import std.gfx;
import std.img;
import std.spatial as s;
import std.color;

def center(v: scene.View) -> Result<long, gfx.Error> { (try v.capture()).pixel(32, 32) }
def rgb(c: long, r: long, g: long, b: long) -> void {
    assert abs(color.red(c) - r) <= 1 && abs(color.green(c) - g) <= 1 && abs(color.blue(c) - b) <= 1,
        f"expected RGB {r},{g},{b}, got {c:08x}"
    assert color.alpha(c) == 255
}

def layers(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    let origin = s.vec3(1e9, -1e9, 1e9)
    let cam = w.add(new scene.Camera(fov: s.deg(90), near: 0.5, far: 8))
    cam.position = origin + s.vec3(0, 0, 3)
    let v = try r.view(cam, 65, 65)
    defer v.close()
    // Near red has the largest radial distance. Blue is added last, but is
    // opaque, so the visible order must still be blue, green, red.
    let red = new scene.Material(0x80ff0000, unlit: true, transparent: true)
    let near = w.mesh(scene.plane(12, 8), red)
    near.position = origin + s.vec3(4, 0, 2)
    let far = w.mesh(scene.plane(8, 8), new scene.Material(0x8000ff00, unlit: true, transparent: true))
    far.position = origin + s.vec3(0, 0, 1)
    let wall = w.mesh(scene.plane(8, 8), new scene.Material(0xff0000ff, unlit: true))
    wall.position = origin
    rgb(try center(v), 128, 64, 63)
    assert !v.dirty() && !(try v.update())
    red.transparent = false
    assert v.dirty() && (try center(v)) == 0x80ff0000
    red.color = 0x00ff0000
    assert (try center(v)) == red.color
    red.transparent = true
    rgb(try center(v), 0, 128, 127)
    assert cam.pick(32.5, 32.5, 65, 65)!.mesh == near
    near.blocks = false
    assert cam.pick(32.5, 32.5, 65, 65)!.mesh == far
    red.color = 0x80ff0000
    wall.position.z += 1.5
    rgb(try center(v), 128, 0, 127)
    // Post sees the blended frame. Its output still has the wall's depth,
    // not the nearer glass or the full-screen post triangle.
    cam.camera.saturation = 0
    let t = try r.device.render_target(65, 65, sample_depth: true)
    defer t.close()
    try r.render_into(cam, t)
    rgb((try t.capture()).pixel(32, 32), 36, 36, 36)
    let probe = new scene.World(daylight: false)
    let eye = probe.add(new scene.Camera())
    eye.position.z = 1
    probe.mesh(scene.plane(2, 2), new scene.Material(unlit: true, texture: try t.depth_view()))
    let z = (try r.capture(eye, 65, 65)).pixel(32, 32)
    assert abs(color.red(z) - 181) <= 1
    wall.visible = false
    cam.camera.saturation = 1
    cam.position = origin
    cam.euler.y = s.deg(180)
    rgb(try center(v), 64, 128, 0)
    // Equal depths keep world insertion order, including after an order change.
    near.position = far.position
    rgb(try center(v), 64, 128, 0)
}

def batches(r: scene.Renderer) -> Result<void, gfx.Error> {
    let d = r.device
    let w = new scene.World(daylight: false)
    w.shadow_map = 64
    let cam = w.add(new scene.Camera())
    let v = try r.view(cam, 65, 65)
    defer v.close()
    let texture = try d.render_target(1, 1)
    defer texture.close()
    try texture.clear(0x80ffffff)
    let front = w.mesh(scene.plane(), new scene.Material(0x80ff0000, unlit: true, transparent: true))
    front.position.z = -1
    let mat = new scene.Material(0x80ffffff, unlit: true, texture: texture, transparent: true)
    let b = w.batch(scene.plane(), mat)
    // The batch origin is behind the eye; its actual bounds are behind red.
    b.mesh.position.z = 2
    b.mesh.tint = 0x80ffffff
    b.place(s.vec3(0, 0, -4), tint: 0x8000ff00)
    let draws = d.draws
    let uploads = r.instance_uploads
    rgb(try center(v), 128, 8, 0)
    assert d.draws == draws + 2 && r.instance_uploads == uploads + 1
    front.visible = false
    rgb(try center(v), 0, 16, 0)
    try texture.clear(0xffffffff)
    assert v.dirty()
    rgb(try center(v), 0, 32, 0)
    assert r.instance_uploads == uploads + 1
    // One draw in insertion order, even when a farther copy arrives last.
    mat.color = 0xffffffff
    b.mesh.reset_tint()
    b.clear()
    b.place(s.vec3(0, 0, -3), tint: 0x8000ff00)
    b.place(s.vec3(0, 0, -4), tint: 0x80ff0000)
    let before = d.draws
    rgb(try center(v), 128, 64, 0)
    assert d.draws == before + 1
    b.clear()
    assert (try center(v)) == w.background
    // A lit, closed puff covers the center twice. At half opacity the two
    // faces together contribute three quarters of the full red intensity.
    let smoke = w.batch(scene.sphere(0.5, 9, 6), new scene.Material(emission: 1.0, transparent: true))
    smoke.place(s.vec3(0, 0, -2), tint: 0xffff0000)
    let full = color.red(try center(v))
    assert full > 100
    let allocations = d.allocations
    let smoke_draws = d.draws
    let smoke_uploads = r.instance_uploads
    smoke.mesh.tint = 0x80ffffff
    rgb(try center(v), full * 3 / 4, 0, 0)
    assert d.draws == smoke_draws + 1 && d.allocations == allocations && r.instance_uploads == smoke_uploads
}

def lighting(r: scene.Renderer) -> Result<void, gfx.Error> {
    let w = new scene.World(daylight: false)
    let cam = w.add(new scene.Camera(fov: s.deg(22)))
    cam.position.z = 4
    let v = try r.view(cam, 65, 65)
    defer v.close()
    w.mesh(scene.plane(4, 4))
    w.sun = s.vec3(1, 0, 1)
    w.sunlight = 2.5
    w.indirect = 0
    let caster = w.mesh(scene.box(0.5, 0.5, 0.5))
    caster.position = s.vec3(1.25, 0, 1.25)
    for size in [0, 128] {
        w.shadow_map = size
        w.shadow_span = 6
        caster.material.transparent = false
        assert color.red(try center(v)) < 8
        caster.material.transparent = true
        assert color.red(try center(v)) > 130 && caster.shadows
    }
    w.shadow_map = 0
    w.sunlight = 0
    w.indirect = 1
    caster.emission = 4
    assert (try center(v)) == 0xff000000
    caster.material.transparent = false
    assert color.red(try center(v)) > 25
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    try layers(r)
    try batches(r)
    try lighting(r)
    r.close()
    assert !d.live_targets
    println(d.backend, ": sorted mesh and batch transparency, depth, post and lighting")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
