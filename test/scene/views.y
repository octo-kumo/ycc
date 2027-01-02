// D25/26. No UI, event loop, frame simulation or manual GL setup.
import std.gfx;
import std.spatial as s;
import std.scene;

const RED = 0xffdf4040
const BLUE = 0xff3464db
const GREEN = 0xff35d960

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World()
    let mat = new scene.Material(color: RED, unlit: true)
    let tile = new scene.Mesh(scene.plane(0.4, 0.4), mat)
    let left = w.add(tile)
    let right = w.add(tile)
    let eye = s.vec3(1e9, -2e9, 3e9)
    left.position = eye + s.vec3(-0.25, 0, -1)
    right.position = eye + s.vec3(0.25, 0, -1)
    right.material = new scene.Material(color: BLUE, unlit: true)
    let c = w.add(new scene.Camera(fov: s.deg(90)))
    c.position = eye
    let a = try r.view(c, 128, 128)
    let b = try r.view(c, 256, 128)
    assert a.dirty() && b.dirty()
    let live = try a.live()
    assert !a.dirty() && b.dirty()
    let copy = try a.snapshot()
    defer copy.close()
    let still = try c.render(r, 128, 128)
    defer still.close()
    assert try b.update()
    assert !b.dirty() && r.uploads == 1 && d.copies == 1
    assert a.frames == 1 && b.frames == 1 && r.frames == 3
    assert d.live_targets == 5 && d.readbacks == 0
    let p = try b.capture()
    assert p.pixel(112, 64) == RED && p.pixel(144, 64) == BLUE
    let quiet = d.draws
    left.position = left.position
    for i in 0..100 { assert !(try a.update()) && !(try b.update()) }
    assert d.draws == quiet
    mat.color = GREEN
    assert a.dirty() && b.dirty()
    let f = try a.capture()
    assert f.pixel(48, 64) == GREEN && f.pixel(80, 64) == BLUE
    assert (try live.capture()).px == f.px
    assert (try copy.capture()).px == (try still.capture()).px
    assert (try copy.capture()).pixel(48, 64) == RED
    assert b.dirty() && b.frames == 1 && a.frames == 2
    try a.resize(100, 100)
    assert live.w == 100 && live.h == 100 && b.texture.w == 256
    assert a.dirty() && (try a.update()) && !a.dirty()
    assert a.resize(0, 4) is Err<gfx.Error> && !a.dirty()
    for i in 0..20 {
        try a.resize(30 + i, 40 + i)
        assert try a.update()
        assert d.live_targets == 5
    }
    let src = try d.render_target(2, 2)
    defer src.close()
    try src.clear(RED)
    mat.color = 0xffffffff
    mat.texture = some(src)
    assert (try a.capture()).pixel(17, 29) == RED
    try src.clear(GREEN)
    assert a.dirty() && (try a.capture()).pixel(17, 29) == GREEN
    let prev = live.revision
    mat.texture = some(live)
    if let { error: e } = a.update() { assert e.code == "feedback" } else { assert false }
    assert live.revision == prev
    mat.texture = some(src)
    src.close()
    assert a.update() is Err<gfx.Error>
    mat.texture = none
    a.close()
    assert live.closed && c.node.world.meshes[1].node.active()
    assert a.capture() is Err<gfx.Error>
    assert try b.update()
    c.camera.fov = 0
    assert b.update() is Err<gfx.Error>
    c.camera.fov = s.deg(50)
    assert try b.update()
    c.node.remove()
    assert b.update() is Err<gfx.Error>
    r.close()
    assert b.texture.closed && d.live_targets == 2
    assert (try still.capture()).pixel(80, 64) == BLUE
    copy.close()
    still.close()
    assert d.live_targets == 0
    println(d.driver, ": persistent views and snapshots ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
