// Xvfb, two windows at different scales, a shared GPU and the managed loop.
import std.window;
import std.gfx;
import std.ui;
import std.spatial as s;
import std.scene;
import std.viewport;

def exercise() -> Result<void, gfx.Error | window.Error> {
    // Bare Xvfb maps both windows at the origin. Leave part of the first
    // exposed: a fully obscured window correctly suspends its timer.
    let editor = try window.open("Editor", 244, 160, 64)
    defer editor.close()
    let preview = try window.open("Preview", 108, 72, 128)
    defer preview.close()
    let device = try gfx.open(editor, require: "present")
    defer device.close()
    let a = try viewport.attach(editor, device)
    defer a.close()
    let b = try viewport.attach(preview, device)
    defer b.close()
    assert viewport.attach(editor, device) is Err<gfx.Error>
    assert a.compositor == b.compositor
    assert a.adaptive() && b.adaptive() && a.render_scale() == 1.0
    b.resolution(scale: 0.75, adaptive: false)
    assert a.adaptive() && !b.adaptive()
    let w = new scene.World()
    let c = w.add(new scene.Camera())
    c.position = s.vec3(0, 0, 2)
    let cube = w.mesh(scene.box())
    a.layout(() => {
        a.viewport(c)
        if ui.every(25) { editor.request_close() }
    })
    b.layout(() => {
        b.viewport(c)
        if ui.every(25) && !editor.alive() { preview.request_close() }
    })
    try viewport.run()
    assert !preview.alive() && !editor.alive()
    assert a.frames > 0 && b.frames > 0 && device.presents >= a.frames + b.frames
    assert !device.readbacks && !device.copies
    assert a.view()!.texture.w == 244 && b.view()!.texture.w == 162 && b.output.w == 216
    assert a.view()! != b.view()! && w.cameras.length == 1
    a.close()
    assert cube.node.alive && !device.closed && !b.view()!.texture.closed && !b.compositor.closed
    b.close()
    assert !device.live_targets && !device.closed
    println("managed presentation: ", device.presents, " swaps, independent UI scales and close")
}
if let { error: e } = exercise() { eprintln(e.message); exit(1) }
