// Infinite backgrounds share exposure and the camera lens, never translation
// or depth writes. Exercise the real eye, post and translucent passes.
import std.scene;
import std.spatial as s;
import std.gfx;
import std.color as clr;

const AXES = "vec3 sky(vec3 d, vec3 sun, vec3 power, vec3 ambient, float t) { return max(d, vec3(0.0)) + vec3(0.0, 0.0, t); }"

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let r = try scene.renderer(d)
    defer r.close()
    let sky = new scene.Sky(AXES)
    let w = new scene.World(sky: sky)
    let lens = new scene.Camera(fov: s.deg(85))
    let camera = w.add(lens)
    let v = try r.view(camera, 137, 75)
    defer v.close()
    let axes = try v.capture()
    assert d.draws == 1 && !v.dirty() && d.live_targets == 2
    assert axes.pixel(10, 64) == 0xff000000
    assert clr.red(axes.pixel(125, 64)) > 200 && clr.green(axes.pixel(12, 9)) > 140
    let origin = s.vec3(-1e9, 1e9, 1e9)
    camera.position = origin
    assert (try v.capture()).px == axes.px
    w.time = 0.36
    assert v.dirty() && clr.blue((try v.capture()).pixel(10, 64)) > 160
    w.time = 0
    try camera.look_at(origin + s.vec3(0, 0, 1))
    assert clr.blue((try v.capture()).pixel(68, 37)) > 200
    try camera.look_at(origin - s.vec3(0, 0, 1))
    let tile = new scene.Material(0xff0040ff, unlit: true)
    let card = w.mesh(scene.plane(1, 1), tile)
    card.position = origin - s.vec3(0, 0, 1)
    let opaque = try v.capture()
    assert opaque.pixel(79, 37) == tile.color && opaque.pixel(130, 37) == axes.pixel(130, 37)
    tile.transparent = true
    tile.color = 0x800040ff
    let mixed = (try v.capture()).pixel(79, 37)
    assert clr.blue(mixed) == 128 && clr.red(mixed) > 40 && clr.red(mixed) < 120
    card.visible = false
    let last = v.texture.revision
    w.sky = some(new scene.Sky("no function"))
    assert v.dirty() && v.update() is Err<gfx.Error> && v.texture.revision == last
    w.sky = none
    w.background = 0x380a0b0c
    assert (try v.capture()).pixel(4, 21) == w.background
    w.sky = some(new scene.Sky())
    w.sun = s.vec3(0, 0, -1)
    let noon = try v.capture()
    let bright = clr.red(noon.pixel(68, 37))
    assert bright > 245 && bright > clr.red(noon.pixel(17, 31))
    lens.antialias = true
    assert clr.red((try v.capture()).pixel(68, 37)) > clr.red(noon.pixel(17, 31))
    let allocations = d.allocations
    lens.exposure = 0
    assert (try v.capture()).pixel(68, 37) == 0xff000000
    lens.exposure = 1
    w.sunlight = 0
    w.ambient = 0
    assert (try v.capture()).pixel(68, 37) == 0xff000000
    w.sky = some(sky)
    assert try v.update()
    assert d.allocations == allocations && !d.copies && !(try v.update())
    r.close()
    assert !d.live_targets && v.texture.closed
    println(d.backend, ": distant sky ok")
}
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
