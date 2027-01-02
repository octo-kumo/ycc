// Both kinds of feedback edge, plus two distinct worlds on one input path.
import std.viewport;
import std.scene;
import std.gfx;
import std.window;
import std.spatial as s;
import std.ui;

const RED = 0xffd13e48
const GREEN = 0xff32d369

def camera(world: scene.World) -> scene.CameraNode {
    let eye = world.add(new scene.Camera(fov: s.deg(90)))
    eye.position = s.vec3(0, 0, 1)
    eye
}

def click(w: window.Window) -> void {
    for down in [1, 0] { assert w.send(window.BUTTON, 128, 128, window.LEFT, down) }
}

def quiet(stage: viewport.Stage) -> Result<void, gfx.Error> {
    for i in 0..3 { let _ = try stage.step(16000) }
    let count = stage.device.draws
    let frames = stage.frames
    for i in 0..8 { assert !(try stage.step(16000)) }
    assert count == stage.device.draws && frames == stage.frames
}

def nested() -> Result<void, gfx.Error> {
    let stage = try viewport.headless(256, 256)
    defer stage.close()
    let a = new scene.World()
    let b = new scene.World()
    let first = camera(a)
    let second = camera(b)
    let portal = a.mesh(scene.plane(1.8, 1.8))
    let screen = b.mesh(scene.plane(1.2, 1.2))
    let clicks = 0
    let controls = ui.surface(() => {
        ui.reduce_motion()
        if ui.space(120).w(120).bg(clicks > 0 ? GREEN : RED).clicked() { clicks++ }
    }, 120, 120, pad: 0, gap: 0)
    defer controls.close()
    let forward = true
    let child = ui.surface(() => {
        ui.reduce_motion()
        stage.viewport(second, forward: forward)
    }, 200, 200, pad: 0, gap: 0)
    defer child.close()
    try stage.panel(portal, child)
    try stage.panel(screen, controls)
    stage.layout(() => { ui.reduce_motion(); stage.viewport(first) })
    // A complete click before the first paint must reach the leaf once.
    click(stage.window)
    assert try stage.step()
    assert clicks == 1 && stage.focus()! == controls
    assert stage.renderer.frames == 2 && stage.panel_draws == 2 && !stage.device.readbacks
    assert (try stage.output.capture()).pixel(128, 128) == GREEN
    try quiet(stage)
    stage.depth = 1
    click(stage.window)
    let _ = try stage.step()
    assert clicks == 1 && stage.focus()! == child
    stage.depth = 8
    forward = false
    child.redraw()
    let _ = try stage.step()
    click(stage.window)
    let _ = try stage.step()
    assert clicks == 1 && stage.focus()! == child
    forward = true
    child.redraw()
    let _ = try stage.step()
    assert stage.window.send(window.BUTTON, 128, 128, window.LEFT, 1)
    let _ = try stage.step()
    assert stage.captured() && stage.focus()! == controls
    portal.visible = false
    let _ = try stage.step()
    assert !stage.captured() && !stage.focus()
    assert stage.window.send(window.BUTTON, 128, 128, window.LEFT, 0)
    portal.visible = true
    let _ = try stage.step()
    assert clicks == 1
    click(stage.window)
    let _ = try stage.step()
    assert clicks == 2
    stage.unpanel(portal)
    assert !stage.focus()
    try quiet(stage)
}

def feedback(shared: bool) -> Result<void, gfx.Error> {
    let stage = try viewport.headless(256, 256)
    defer stage.close()
    let world = new scene.World()
    let eye = camera(world)
    let portal = world.mesh(scene.plane(1.6, 1.6))
    let feed = try stage.renderer.view(eye, 128, 128)
    defer feed.close()
    let child = ui.surface(() => {
        ui.reduce_motion()
        if shared { stage.feed(feed) } else { stage.viewport(eye) }
    }, 128, 128, pad: 0, gap: 0)
    defer child.close()
    try stage.panel(portal, child, adaptive: false)
    stage.layout(() => {
        ui.reduce_motion()
        stage.feed(feed, 128, 128, key: 3)
        stage.feed(feed, 128, 128, key: 5)
    })
    assert try stage.step()
    assert stage.feedbacks > 0 && stage.panel_draws == 1 && feed.frames == 1
    assert stage.renderer.frames == (shared ? 1 : 2)
    assert !feed.dirty() && !stage.device.readbacks && !stage.device.copies
    try quiet(stage)
    let before = feed.frames
    world.background = RED
    assert try stage.step()
    assert feed.frames == before + 1 && (try stage.output.capture()).pixel(1, 1) == RED
    try quiet(stage)
    stage.layout(() => { ui.text("Done") })
    assert try stage.step()
    assert !stage.view(3) && !stage.view(5) && !feed.closed
    stage.close()
    assert feed.texture.closed && stage.device.live_targets == 0
}

def exercise() -> Result<void, gfx.Error> {
    try nested()
    try feedback(false)
    try feedback(true)
    println("nested UI, forwarding, cancellation and idle feedback ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
