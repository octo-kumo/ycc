// A real producer -> texture -> clipped UI -> texture round trip. Only the
// assertions capture pixels. A missing GLES3 device is an integration failure.
import std.gfx;
import std.ui;

const RED = 0xffe03010;
const BLUE = 0xff1050d0;
const GREEN = 0xff10bb60;
const WHITE = 0xffffffff;

let passes = 0;
let clicks = 0;
def stripes() -> void {
    passes++
    ui.reduce_motion()
    assert ui.width() == 64 && ui.height() == 32
    if ui.space(16).wide().bg(RED).accessible("Top").clicked() { clicks++ }
    ui.space(16).wide().bg(BLUE)
}

// Draw with a different VAO, program, depth test and blend mode first.
def other_draw(d: gfx.Device, t: gfx.Texture) -> Result<void, gfx.Error> {
    let m = try d.mesh([-1.0f, -1.0f, 3.0f, -1.0f, -1.0f, 3.0f], [0, 1, 2], [2]);
    defer m.close();
    let p = try d.pipeline("#version 300 es\nlayout(location=0) in vec2 xy; void main(){gl_Position=vec4(xy,-1.,1.);}",
        "#version 300 es\nprecision highp float; out vec4 c; void main(){c=vec4(0.,0.,0.,1.);}", [2]);
    defer p.close();
    try t.draw(p, m);
}

def exercise() -> Result<void, gfx.Error> {
    let src = ui.surface(stripes, 64, 32, pad: 0, gap: 0);
    assert src.update() && !src.render_gles(64, 32);
    let d = try gfx.open(backend: "gles");
    defer d.close();
    defer ui.release_gles();
    let a = try d.render_target(128, 64);
    defer a.close();
    let b = try d.render_target(24, 24);
    defer b.close();
    let output = try d.render_target(200, 120);
    defer output.close();
    assert src.send_click("Top") && src.update() && clicks == 1;
    let count = passes;
    let place = src.find("Top");
    try a.clear();
    assert src.render_gles(a.w, a.h);
    try a.resize(32, 16);
    try a.clear();
    assert src.render_gles(a.w, a.h);
    assert src.find("Top") == place && src.focused() && clicks == 1 && passes == count;
    try b.clear(GREEN);
    let first = try a.gles_name();
    let second = try b.gles_name();
    let panel = ui.surface(() => {
        ui.stack(() => {
            ui.gles_texture(first, 48, 40, key: 7).at(0, 0)
        }).w(36).h(32).at(4, 4).clip()
        ui.gles_texture(second, 32, 32, key: 8).at(50, 4).round(8)
        ui.gles_texture(first, 20, 20, key: 9, flip_y: false).at(60, 10)
        ui.space(4).w(4).at(14, 10).bg(WHITE)
        ui.text("glyphs").at(4, 38)
    }, 100, 60, pad: 0, gap: 0);
    assert panel.update();
    let r = panel.bounds(7)!;
    assert r.w == 48 && r.h == 40 && r.x1 == 40 && r.y1 == 36;
    assert panel.accepts(7, 39, 35) && !panel.accepts(7, 40, 35);
    assert !panel.accepts(8, 65, 12) && panel.accepts(9, 65, 12);
    assert !panel.accepts(8, 50, 4) && panel.accepts(8, 54, 9);
    try a.clear();
    assert !panel.render_gles(a.w, a.h); // reject drawing from the active color attachment
    assert src.render_gles(a.w, a.h);
    try output.clear();
    try other_draw(d, output);
    assert panel.render_gles(output.w, output.h);
    assert d.readbacks == 0 && d.uploads == 0;
    let im = try output.capture();
    assert im.pixel(16, 18) == RED && im.pixel(16, 64) == BLUE;
    assert im.pixel(82, 18) == WHITE && im.pixel(16, 74) == WHITE;
    assert im.pixel(32, 24) == WHITE; // UI on top of external texture
    assert im.pixel(100, 8) == WHITE && im.pixel(110, 34) == GREEN;
    assert im.pixel(130, 26) == BLUE && im.pixel(130, 52) == RED;

    // The same painted UI can use a second context. External names cannot.
    let text = ui.surface(() => { ui.text("A"); }, 32, 32, pad: 0);
    assert text.update();
    try output.clear();
    assert text.render_gles(output.w, output.h);
    let expected = try output.capture();
    let other = try gfx.open(backend: "gles");
    defer other.close();
    let temp = try other.render_target(output.w, output.h);
    try temp.clear();
    assert !panel.render_gles(temp.w, temp.h);
    assert text.render_gles(temp.w, temp.h);
    assert (try temp.capture()).px == expected.px;
    ui.release_gles();
    temp.close();
    other.close();
    try output.clear();
    assert panel.render_gles(output.w, output.h);
    assert (try output.capture()).px == im.px;
    ui.release_gles();
    try output.clear();
    assert panel.render_gles(output.w, output.h);
    assert (try output.capture()).px == im.px;
    b.close();
    assert !panel.render_gles(output.w, output.h);
    println("ui surfaces: GLES composition passed");
}

if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1); }
