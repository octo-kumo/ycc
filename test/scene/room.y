// Repeatable raw input and GPU trace for the same studio as examples/scene.
import { Studio, build, block, label } from "../../examples/scene/studio.y";
import std.ui;
import std.scene;
import std.window;
import std.viewport;
import std.gfx;
import std.spatial as s;
import std.color;

// Project known logical positions. Do not query the UI for a hit target.
def point(stage: viewport.Stage, room: Studio, x: float, y: float) -> s.Vec2 {
    let t = stage.view()!.texture
    let p = room.monitor.node.matrix().point(s.vec3((x / 640 - 0.5) * 1.12, (0.5 - y / 360) * 0.63, 0))
    room.camera.project(p, t.w, t.h)!
}

def click(stage: viewport.Stage, at: s.Vec2) -> Result<void, gfx.Error> {
    for down in [1, 0] { assert stage.window.send(window.BUTTON, at.x as long, at.y as long, window.LEFT, down) }
    let _ = try stage.step(16000);
}

def exercise() -> Result<void, gfx.Error> {
    let room = try build()
    defer room.surface.close()
    let stage = try viewport.headless(960, 600)
    defer stage.close()
    let device = stage.device
    try stage.panel(room.monitor, room.surface)
    stage.orbit(room.camera, room.target)
    stage.layout(() => { stage.viewport(room.camera) })
    assert try stage.step()
    // The only CPU transfers are dirty glyph/image atlas rows, never the
    // panel or view pixels. Each replay is a real instanced device draw.
    assert !device.readbacks && device.uploads == stage.compositor.uploads && !device.copies
    assert stage.compositor.draws == 2 && stage.compositor.uploads > 0
    let lit = try stage.output.capture()
    let power = point(stage, room, 142, 280)
    let desk = room.camera.project(s.vec3(0.61, 0.72, 0.17), 960, 600)!
    let hot = color.red(lit.pixel(desk.x as long, desk.y as long))
    assert room.lamp.enabled && room.label == "Desk lamp"
    try click(stage, power)
    assert !room.lamp.enabled && stage.focus()! == room.surface
    assert device.readbacks == 1 && device.uploads == stage.compositor.uploads
    let cool = color.red((try stage.output.capture()).pixel(desk.x as long, desk.y as long))
    assert hot > cool + 40
    room.block(true)
    assert try stage.step()
    try click(stage, power)
    assert !room.lamp.enabled
    try click(stage, point(stage, room, 390, 148))
    assert room.lamp.intensity < 0.35
    room.block(false)
    let _ = try stage.step()
    try click(stage, power)
    assert room.lamp.enabled
    try click(stage, point(stage, room, 554, 275))
    let pose = room.camera.node.matrix()
    assert room.surface.typing_text() && stage.window.send(window.TEXT, 87)
    let _ = try stage.step()
    assert room.label == "Desk lampW" && room.camera.node.matrix() == pose
    assert stage.window.send(window.FOCUS, 0)
    for i in 0..40 { let _ = try stage.step(25000) }
    let frames = stage.frames
    let draws = device.draws
    for i in 0..20 { assert !(try stage.step(25000)) }
    assert stage.frames == frames && draws == device.draws && device.readbacks == 2
    assert !device.copies && device.uploads == stage.compositor.uploads
    assert stage.window.send(window.FOCUS, 1) && stage.window.send(window.WHEEL, 40, 40, 0, 3840)
    assert try stage.step()
    assert room.camera.node.matrix() != pose
    assert stage.window.send(window.RESIZE, 1200, 750, 128)
    assert try stage.step()
    try click(stage, point(stage, room, 142, 280))
    assert !room.lamp.enabled
    println(device.backend, ": ", device.driver, " / ", device.version)
    println("desk red ", hot, " -> ", cool, "; ", stage.frames, " frames, ", device.draws, " draws, ",
        device.allocations, " target allocations, ", device.readbacks, " diagnostic captures")
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
