// A std.viewport window in a page: a lit scene under a UI, input, saved files
// and the error a lost WebGL context leaves. Driven by browser.test.mjs.
import std.viewport;
import std.window;
import std.scene;
import std.ui;
import std.fs;
import std.web;

def show(line: str) -> void { web.eval("void (globalThis.seen = (globalThis.seen ?? '') + '" + line + "\\n')"); }

def run() -> Result<void, viewport.Error> {
    let stage = try viewport.open("Window", 640, 360)
    defer stage.close()
    let world = new scene.World()
    let eye = world.add(new scene.Camera())
    eye.position.z = 3.0
    let cube = world.mesh(scene.box(1, 1, 1), new scene.Material(color: 0xffdd2211))
    let _ = cube
    stage.layout(() => {
        stage.viewport(eye)
        if ui.button("Press", key: 7).at(20, 20).w(120).h(40).clicked() { show("clicked") }
    })
    stage.on_event(e => {
        if e.kind == window.KEY && e.b && !e.d {
            show(f"key {e.a}")
            if e.a == 'S' {
                let wrote = fs.write_text("/home/web/w118.txt", "kept") is Ok<long>
                show(f"stored {wrote && web.persist()}")
            }
        }
        if e.kind == window.SUSPEND { show(f"suspend {e.a}") }
    })
    let first = try stage.step()
    let image = try stage.output.capture()
    let middle = image.pixel(image.w / 2, image.h / 2)
    show(f"{first} {stage.device.backend} {image.w}x{image.h} red {(middle >> 16 & 255) > 2 * (middle & 255) + 20}")
    stage.animate(us => {}, fps: 60)
    try viewport.run()
}

if let { error: e } = run() { eprintln(e.message); exit(3) }
