// A display inside a perspective view inside a clipped UI. Headless GPU,
// simulated raw window events; no bypasses via widget ids or synthetic clicks.
import std.gfx;
import std.window;
import std.ui;
import std.scene;
import std.spatial as s;
import std.viewport;

let count = 0
let level = 50
let label = ""
let disabled = false
let colors = [0xffe16153, 0xff34ac75, 0xff3163c9, 0xffe9bb28, 0xff7b25bf]
let markers = [s.vec2(20, 20), s.vec2(300, 20), s.vec2(20, 140), s.vec2(300, 140), s.vec2(160, 80)]

def controls() -> void {
    ui.reduce_motion()
    for i in 0..5 {
        let at = markers[i]
        let b = ui.space(34).w(34).at((at.x as long) - 17, (at.y as long) - 17).bg(colors[i])
        if disabled { b.disabled() }
        if b.clicked() { count += 1 << i }
    }
    level = ui.slider(level, 0, 100)
    ui.last().w(170).at(75, 22)
    label = ui.input(label, "Type here")
    ui.last().w(180).at(70, 106)
}

type Setup = { stage: viewport.Stage, camera: scene.CameraNode, mesh: scene.MeshNode, panel: ui.Surface }

def screen_pos(a: Setup, at: s.Vec2) -> s.Vec2 {
    let stage = a.stage
    let t = stage.view(7)!.texture
    let point = a.mesh.node.matrix().point(s.vec3(at.x / 160 - 1, 0.5 - at.y / 160, 0))
    let pos = a.camera.project(point, t.w, t.h)!
    let scale = (stage.window.scale() as float) / 64
    pos + s.vec2(40, 26) * scale
}

def send(w: window.Window, at: s.Vec2, down: bool) -> void {
    assert w.send(window.BUTTON, at.x as long, at.y as long, window.LEFT, down ? 1 : 0)
}
def click(a: Setup, at: s.Vec2) -> Result<void, gfx.Error> {
    let where = screen_pos(a, at)
    send(a.stage.window, where, true)
    send(a.stage.window, where, false)
    let _ = try a.stage.step(16000);
}

def verify(a: Setup) -> Result<void, gfx.Error> {
    let stage = a.stage
    let surface = a.panel
    let v = stage.view(7)!
    let before = count
    let im = try stage.output.capture()
    for i in 0..5 {
        let pos = screen_pos(a, markers[i])
        assert im.pixel(pos.x as long, pos.y as long) == colors[i]
        try click(a, markers[i])
        assert count == before + (1 << (i + 1)) - 1
    }
    assert surface.width() == 320 && surface.height() == 160
    assert stage.focus()! == surface && !stage.captured()
    assert stage.view(7)! == v
    disabled = true
    surface.redraw()
    let _ = try stage.step()
    try click(a, markers[0])
    assert count == before + 31
    disabled = false
    surface.redraw()
}

def exercise() -> Result<void, gfx.Error> {
    let stage = try viewport.headless(720, 532)
    defer stage.close()
    let w = stage.window
    let d = stage.device
    let world = new scene.World(daylight: false)
    let camera = world.add(new scene.Camera(fov: s.deg(54)))
    camera.position = s.vec3(0, 0, 2.3)
    let monitor = world.mesh(scene.plane(2, 1))
    monitor.euler = s.vec3(0.12, -0.42, 0.02)
    let original = monitor.material
    let panel = ui.surface(controls, 320, 160, pad: 0, gap: 0)
    defer panel.close()
    try stage.panel(monitor, panel)
    let mirror = world.add(monitor.mesh)
    mirror.position = s.vec3(10, 0, 0)
    try stage.panel(mirror, panel)
    assert mirror.material.texture! == monitor.material.texture!
    let a: Setup = { stage, camera, mesh: monitor, panel }
    let overlay = false
    let overlay_clicks = 0
    stage.layout(() => {
        ui.reduce_motion()
        stage.viewport(camera, ui.width() - 80, ui.height() - 52, key: 7).at(40, 26)
        if overlay && ui.space(100).w(100).at(ui.width()/2-50, ui.height()/2-50).bg(0xffaaaaaa).clicked() { overlay_clicks++ }
    })
    stage.orbit(camera, s.vec3(0, 0, 0))
    assert try stage.step()
    assert stage.frames == 1 && stage.panel_draws == 1 && panel.frames_drawn() == 1
    assert stage.renderer.frames == 1 && d.readbacks == 0 && d.uploads == stage.compositor.uploads
    assert stage.compositor.draws == 2 && d.uploads == 1 // glyph rows only
    assert stage.view(7)!.texture.w == 640 && stage.view(7)!.texture.h == 480
    let first_width = monitor.material.texture!.w
    try verify(a)
    overlay = true
    stage.redraw()
    let _ = try stage.step()
    try click(a, markers[4])
    assert count == 31 && overlay_clicks == 1
    overlay = false
    stage.redraw()
    let blocker = world.mesh(scene.plane(1.2, 1.1), new scene.Material(color: 0xff174338, unlit: true))
    try blocker.node.reparent(monitor.node)
    blocker.position = s.vec3(-0.5, 0, 0.04)
    assert try stage.step()
    let at = screen_pos(a, markers[0])
    assert (try stage.output.capture()).pixel(at.x as long, at.y as long) == 0xff174338
    try click(a, markers[0])
    assert count == 31
    try click(a, markers[1])
    assert count == 33
    blocker.visible = false
    assert w.send(window.RESIZE, 1600, 1160, 128)
    assert try stage.step()
    assert monitor.material.texture!.w > first_width
    assert stage.view(7)!.texture.w == 1440 && stage.view(7)!.texture.h == 1056
    try verify(a)

    let pose = camera.node.matrix()
    let start = screen_pos(a, s.vec2(160, 34))
    send(w, start, true)
    let _ = try stage.step()
    assert panel.captured() && stage.captured()
    assert w.send(window.MOVE, w.width() + 100, w.height()/2)
    let _ = try stage.step()
    assert level == 100 && panel.captured()
    send(w, s.vec2(-150, 550), false)
    let _ = try stage.step()
    assert level == 0 && !panel.captured() && !stage.captured()
    send(w, start, true)
    let _ = try stage.step()
    assert panel.captured() && stage.captured()
    assert w.send(window.FOCUS, 0)
    let _ = try stage.step()
    assert !panel.captured() && !stage.captured() && !stage.focus()
    assert w.send(window.FOCUS, 1)
    try click(a, s.vec2(161, 125))
    assert panel.typing_text() && stage.focus()! == panel
    assert w.send(window.KEY, 87, 1) && w.send(window.TEXT, 87) && w.send(window.KEY, 87, 0)
    assert w.send(window.TEXT, 0x4e16)
    let _ = try stage.step()
    assert label == "W世" && camera.node.matrix() == pose
    let reads = d.readbacks
    for i in 0..4 { let _ = try stage.step(16000) }
    let frames = stage.frames
    let draws = d.draws
    for i in 0..16 { assert !(try stage.step(16000)) }
    assert stage.frames == frames && d.draws == draws && d.readbacks == reads
    send(w, s.vec2(98, 72), true)
    assert w.send(window.MOVE, 170, 150)
    send(w, s.vec2(170, 150), false)
    assert try stage.step()
    assert camera.node.matrix() != pose && !panel.focused()
    stage.unpanel(monitor)
    assert monitor.material == original && !mirror.material.texture!.closed
    let live = mirror.material.texture!
    stage.unpanel(mirror)
    assert live.closed && panel.width() == 320
    stage.close()
    assert d.closed && !d.live_targets && camera.node.alive
    println(d.driver, ": composition, capture and idle ok")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
