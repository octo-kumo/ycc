// ./ynew run examples/scene/main.y
// ./ynew run examples/scene/main.y -- --capture study.png
import studio;
import std.ui;
import std.viewport;
import std.img;

const INK = 0xff101e2c
const GOLD = 0xffffbd72

def study(path: str) -> Result<void, viewport.Error> {
    let stage = try (path == "" ? viewport.open("Evening study", 1120, 760) : viewport.headless(1120, 760))
    let room = try studio.build() catch { viewport.Error e => { stage.close(); fail e } }
    defer room.surface.close()
    defer stage.close()
    try stage.panel(room.monitor, room.surface)
    let eye = room.camera.position
    let rotation = room.camera.orientation
    stage.orbit(room.camera, room.target, min_radius: 0.55, max_radius: 5)
    stage.layout(() => {
        ui.dark(true)
        ui.accent(GOLD)
        let theme = ui.theme
        theme.bg = INK
        ui.row(() => {
            ui.icon("lamp", 24).color(GOLD)
            if ui.width() > 500 { ui.text("Evening study").size(19).medium() }
            ui.spacer()
            if ui.button(room.occluder.visible ? "Remove book" : "Stand up book", "book").clicked() {
                room.block(!room.occluder.visible)
            }
            if ui.button("Reset view", "rotate-ccw").ghost().clicked() {
                room.camera.position = eye
                room.camera.orientation = rotation
            }
        }).h(62).pad(18, 0).gap(12).wide()
        stage.viewport(room.camera)
        ui.row(() => {
            ui.space(9).w(9).circle().bg(room.lamp.enabled ? GOLD : 0xff637485)
            ui.text(room.label).medium().nowrap()
            ui.text(room.lamp.enabled ? "On" : "Off").color(GOLD)
            ui.spacer()
            if ui.width() > 690 {
                ui.text("Use the monitor  ·  Drag elsewhere to orbit  ·  Scroll to zoom").size(14).color(0xffc1cedb)
            }
        }).h(42).pad(20, 0).gap(9).wide()
    })
    if path == "" { try viewport.run(); return; }
    let _ = try stage.step()
    let image = try stage.output.capture()
    if let { error: e } = image.save(path) { fail { code: "image", message: e.message } }
    let d = stage.device
    println(d.backend, ": ", d.driver, " / ", d.version)
    println(d.draws, " GPU draws, ", d.allocations, " target allocations, ", d.readbacks, " explicit capture: ", path)
}

let args = argv()
if args.length != 1 && !(args.length == 3 && args[1] == "--capture") {
    eprintln("usage: study [--capture FILE.png]")
    exit(2)
}
if let { error: e } = study(args.length == 1 ? "" : args[2]) { eprintln(e.code, ": ", e.message); exit(1) }
