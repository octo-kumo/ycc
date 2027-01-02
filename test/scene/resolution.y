// Synthetic wall times for repeatability; real camera, compositor and input below.
import { Controller, controller, reset, settle, sample } from "../../src/y/std/viewport/quality.y";
import std.viewport;
import std.scene;
import std.window;
import std.spatial as s;
import std.ui;

def frames(c: Controller, n: long, work: long, period = 10000, rendered = true) -> void {
    for i in 0..n { c.sample(work, period, rendered) }
}

def feedback() -> void {
    let c = controller(true)
    frames(c, 3, 500000) // startup
    for i in 0..8 {
        frames(c, 11, 10500)
        frames(c, 1, 500000) // isolated spikes
        assert c.scale == 1.0
    }
    frames(c, 60, 20000, period: 0)
    frames(c, 60, 20000, period: 25000)
    frames(c, 11, 20000)
    c.settle() // resize invalidates the partial measurement
    frames(c, 3, 500000)
    frames(c, 11, 20000)
    assert c.scale == 1.0
    frames(c, 1, 20000)
    assert c.scale == 0.90
    frames(c, 120, 0, rendered: false)
    assert c.render_us == 0 && c.scale == 0.90
    // Pixel-sensitive work falls after each cut. Stop at the minimum.
    for us in [18000, 16000, 14000, 12000] { frames(c, 15, us) }
    frames(c, 60, 12000)
    assert c.scale == 0.60
    frames(c, 48, 5000)
    frames(c, 12, 8500) // a marginal window resets recovery
    frames(c, 59, 5000)
    assert c.scale == 0.60
    frames(c, 1, 5000)
    assert abs(c.scale - 0.65) < 1e-8
    frames(c, 600, 5000)
    assert c.scale == 1.0

    let cpu = controller(true, scale: 0.85, minimum: 0.72)
    frames(cpu, 15, 20000)
    assert cpu.scale == 0.75
    frames(cpu, 15, 20000)
    for i in 0..240 { cpu.sample(20000, 10000, true); assert cpu.scale == 0.85 }
    cpu.reset()
    frames(cpu, 15, 20000)
    frames(cpu, 15, 16000)
    assert cpu.scale == 0.72
    frames(cpu, 600, 5000)
    assert cpu.scale == 0.85
    let fixed = controller(false, scale: 0.8)
    frames(fixed, 15, 30000)
    assert fixed.scale == 0.8 && fixed.render_us == 30000
}

const RED = 0xffcc2233
const GREEN = 0xff22bb44

def exercise() -> Result<void, viewport.Error> {
    let stage = try viewport.headless(400, 240)
    defer stage.close()
    assert !stage.adaptive() && stage.render_scale() == 1.0
    let w = stage.window
    let world = new scene.World()
    let eye = world.add(new scene.Camera(fov: s.deg(90)))
    eye.position.z = 1
    let monitor = world.mesh(scene.plane(2, 1))
    let clicks = 0
    let controls = ui.surface(() => {
        ui.reduce_motion()
        ui.space(100).w(200).bg(GREEN)
        if ui.space(20).w(20).at(140, 20).bg(RED).clicked() { clicks++ }
    }, 200, 100, pad: 0, gap: 0)
    defer controls.close()
    try stage.panel(monitor, controls)
    let other = new scene.World()
    let feed = try stage.renderer.view(other.add(new scene.Camera()), 71, 43)
    defer feed.close()
    stage.layout(() => {
        ui.reduce_motion()
        stage.viewport(eye, 320, 200).at(40, 20)
        stage.feed(feed, 32, 24, key: 2).at(0, 0)
        for x in 0..16 { ui.space(10).w(1).at(160+x, 115).bg(x % 2 ? RED : GREEN) }
    })
    assert try stage.step()
    let view = stage.view()!
    let t = view.texture
    assert stage.device.readbacks == 0
    for scale in [1.0, 0.5] {
        if scale != 1.0 {
            // Resize even under capture: release still reaches the same button.
            assert w.send(window.BUTTON, 250, 100, window.LEFT, 1)
            let _ = try stage.step()
            assert stage.captured() && controls.captured()
            stage.resolution(scale: scale, adaptive: false)
            assert try stage.step()
            assert w.send(window.BUTTON, 250, 100, window.LEFT, 0)
            let _ = try stage.step()
            assert clicks == 2 && !stage.captured()
        }
        assert !stage.adaptive() && stage.render_scale() == scale
        assert view == stage.view()! && t == view.texture && t.filtered
        assert t.w == (320 * scale) as long && t.h == (200 * scale) as long
        assert feed == stage.view(2)! && feed.texture.w == 71 && feed.texture.h == 43 && feed.frames == 1
        assert stage.output.w == 400 && stage.output.h == 240
        let image = try stage.output.capture()
        assert image.pixel(250, 100) == RED && image.pixel(200, 120) == GREEN
        for x in 0..16 { assert image.pixel(160+x, 120) == (x % 2 ? RED : GREEN) }
        let p = stage.viewport_point(250, 100)!
        assert p == s.vec2(210.5, 80.5) * scale
        let hit = eye.pick(p.x, p.y, t.w, t.h)!
        assert hit.mesh == monitor && abs(hit.uv.x - 0.7525) < 1e-6 && abs(hit.uv.y - 0.695) < 1e-6
        let before = clicks
        for down in [1, 0] { assert w.send(window.BUTTON, 250, 100, window.LEFT, down) }
        let _ = try stage.step()
        assert clicks == before + 1 && stage.focus() == some(controls)
    }
    assert w.send(window.RESIZE, 800, 480, 128)
    assert try stage.step()
    assert t.w == 320 && t.h == 200 && stage.output.w == 800 && stage.output.h == 480
    assert stage.viewport_point(500, 200)! == s.vec2(210.25, 80.25)
    stage.resolution(scale: 0.8, adaptive: true, minimum: 0.65)
    stage.animate(us => { assert us == 500000 }, fps: 1000)
    assert try stage.step(500000)
    assert stage.adaptive() && t.w == 512 && t.h == 320 && stage.render_us() > 0
    // Seed the first window to just before a cut. The 12th sample must
    // come from painting a real implicit view (its cost is trimmed either
    // way); repainting the feed must not contribute any samples.
    frames(stage.quality, 13, 2000, stage.period)
    let before = view.frames
    for i in 0..30 {
        other.time += 1.0 // fresh explicit feed only
        let _ = try stage.step(500000)
        assert stage.render_us() == 0 && stage.render_scale() == 0.8
    }
    assert view.frames == before && feed.frames == 31
    world.time += 1.0
    assert try stage.step(500000)
    assert stage.render_scale() == 0.8
    world.time += 1.0
    assert try stage.step(500000)
    assert abs(stage.render_scale() - 0.70) < 1e-8 && t.w == 448 && t.h == 280
    stage.stop_animation()
    assert try stage.step()
    assert stage.render_scale() == 0.8 && t.w == 512 && t.h == 320
    let draws = stage.device.draws
    for i in 0..10 { assert !(try stage.step()) }
    assert stage.device.draws == draws && stage.device.readbacks == 2 && !stage.device.copies
    println(stage.device.backend, ": adaptive resolution, native UI, picks, feeds and idle ok")
}
feedback()
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
