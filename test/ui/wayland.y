// A real Wayland surface: a missing drawable height used to leave the GPU
// window blank. Require valid geometry and a usable second, partial frame.
import std.ui;

ui.window("ytest Wayland", 440, 280);
println(ui.backend());
let requested = false;
let active = false;
let before = 0;
let painted = false;
while ui.frame() {
    ui.title("Surface")
    if ui.button("Continue").clicked() { active = true; before = ui.frames_drawn() }
    if active { ui.text("Ready") }
    if !requested && ui.frames_drawn() > 0 { requested = ui.send_click("Continue") }
    if active && ui.frames_drawn() > before {
        let at = ui.find("Ready");
        painted = at >= 0 && (at >> 32) < ui.width() && (at & 0xffffffff) < ui.height();
        ui.quit()
    }
    ui.redraw()
}
if !painted { exit(1) }
