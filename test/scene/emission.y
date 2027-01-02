// No point lights, sky or sun. Only a white receiver is visible. Two
// out-of-shot monitors share a live texture, then change independently.
import std.gfx;
import std.scene;
import std.spatial as s;
import std.color as clr;
import std.ui;

def center(v: scene.View) -> Result<long, gfx.Error> {
    (try v.capture()).pixel(64, 64)
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open()
    defer d.close()
    let paint = try ui.compositor(d)
    defer paint.close()
    let src = try d.render_target(37, 19)
    defer src.close()
    try src.clear(0xffff0000)
    let r = try scene.renderer(d)
    defer r.close()
    let w = new scene.World(daylight: false)
    let cam = w.add(new scene.Camera(fov: s.deg(22)))
    cam.position = s.vec3(0, 0, 4)
    let v = try r.view(cam, 129, 129)
    defer v.close()
    let other = try r.view(cam, 65, 65)
    defer other.close()
    w.mesh(scene.plane(4, 4))
    let display = new scene.Material(texture: src, emission: 1.0, unlit: true)
    let left = w.mesh(scene.plane(1.6, 2), display)
    left.position = s.vec3(-1.2, 0, 1)
    left.euler = s.vec3(0, s.deg(90), 0)
    let right = w.add(left.mesh)
    right.position = s.vec3(1.2, 0, 1)
    right.euler = s.vec3(0, s.deg(-90), 0)

    // One reduction, not one per placement or view. No GPU -> CPU path
    // except explicit diagnostic captures, and no work once settled.
    assert try v.update()
    assert d.draws == 4 && d.readbacks == 0 && d.uploads == 0
    assert try other.update()
    assert d.draws == 7 && !v.dirty() && !other.dirty()
    assert !(try v.update()) && d.draws == 7
    let red = try center(v)
    assert clr.red(red) > 100 && !clr.green(red) && !clr.blue(red)
    try src.clear(0xff00ff00)
    assert v.dirty() && other.dirty() && (try v.update())
    assert d.draws == 11 && d.readbacks == 1 && d.uploads == 0
    let green = try center(v)
    assert !clr.red(green) && clr.green(green) == clr.red(red) && !clr.blue(green)

    // A new resolution must not change emitted energy. The unlit material
    // still honors per-placement emission strength and removal.
    try src.resize(128, 64)
    try src.clear(0xff00ff00)
    assert (try center(v)) == green
    right.emission = 0
    let single = try center(v)
    assert clr.green(single) > 50 && clr.green(single) < clr.green(green) - 20
    right.reset_emission()
    // Override just one placement; changing the world default should not
    // change how bright the display itself appears.
    w.emission_gain = 0
    assert v.dirty() && (try center(v)) == 0xff000000
    left.emission_gain = 1
    assert (try center(v)) == single && !v.dirty()
    w.emission_gain = 0.5
    let partial = try center(v)
    assert clr.green(partial) > clr.green(single) && clr.green(partial) < clr.green(green)
    left.reset_emission_gain()
    assert (try center(v)) == single
    w.emission_gain = 1
    assert (try center(v)) == green

    // Real UI replay. Two displays each half red, half green should give
    // one display's worth of each channel, not the mean of encoded sRGB.
    let panel = ui.surface(() => {
        ui.reduce_motion()
        ui.space(16).wide().bg(0xffff0000)
        ui.space(16).wide().bg(0xff00ff00)
    }, 64, 32, pad: 0, gap: 0)
    defer panel.close()
    assert panel.update()
    try panel.render_into(paint, src)
    let reads = d.readbacks
    assert v.dirty() && (try v.update()) && d.readbacks == reads && d.uploads == 0
    let stripes = try center(v)
    assert abs(clr.red(stripes) - clr.green(single)) <= 2
    assert abs(clr.green(stripes) - clr.green(single)) <= 2 && !clr.blue(stripes)
    try src.clear(0xff00ff00)
    assert (try center(v)) == green

    let blue = try d.render_target(1, 1)
    defer blue.close()
    try blue.clear(0xff0000ff)
    right.material = new scene.Material(texture: blue, emission: 1.0)
    let before = d.draws
    let mixed = try center(v)
    assert d.draws == before + 4 && !clr.red(mixed)
    assert clr.green(mixed) == clr.green(single) && clr.blue(mixed) == clr.green(single)
    right.node.remove()
    assert (try center(v)) == single
    w.indirect = 0
    try src.clear(0xffff0000)
    let draws = d.draws
    assert (try center(v)) == 0xff000000 && d.draws == draws + 2
    w.indirect = 1
    assert clr.red(try center(v)) == clr.green(single)
    left.material = new scene.Material(color: 0xff804020, emission: 0.5)
    left.position = s.vec3(0, 0, 1)
    left.euler = s.vec3(0, 0, 0)
    let visible = try center(v)
    assert clr.red(visible) > clr.green(visible)
    left.emission_gain = 0
    assert v.dirty() && (try center(v)) == visible
    left.node.remove()
    assert (try center(v)) == 0xff000000
    r.close()
    paint.close()
    assert d.live_targets == 2 && !src.closed && !blue.closed
    println(d.driver, ": textured emission ok")
}

if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
