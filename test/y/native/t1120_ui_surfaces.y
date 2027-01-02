// Independent immediate-mode descriptions without a window or a graphics driver.
import std.ui;
import std.img;

let name = "";
let other = "";
let left_count = 0;
let right_count = 0;
let left_passes = 0;
let ticks = 0;
let width = 0;

def controls() -> long {
    let n = ui.state(0);
    if ui.button("Add").clicked() { n.set(n.get() + 1) }
    ui.text(f"count {n.get()}")
    n.get()
}

def left_view() -> void {
    left_passes++
    width = ui.width()
    ui.reduce_motion()
    ui.dark(true)
    left_count = controls()
    name = ui.input(name, "Name")
    if ui.every(100) { ticks++ }
}

def right_view() -> void {
    assert ui.backend() == "offscreen"
    ui.reduce_motion()
    right_count = controls()
    other = ui.input(other, "Name")
}

let a = ui.surface(left_view, width: 320, height: 190);
let b = ui.surface(right_view, 250, 210);
let alias = a;
assert a.dirty() && b.dirty()
assert a.wake_in() == 0 && b.wake_in() == 0
assert a.update() && b.update()
assert a.width() == width && b.height() == 210
assert a.snapshot().pixel(0, 0) == 0xff000000
assert b.snapshot().pixel(0, 0) == 0xffffffff
assert a.send_click("Add") && b.send_click("Name")
b.send_text("Two")
assert a.update() && left_count == 1 && right_count == 0 && other == ""
assert a.cursor() == ui.HAND && b.cursor() == ui.ARROW
assert alias.find("count 1") >= 0 && b.find("count 0") >= 0
assert b.update() && other == "Two" && b.typing_text() && !a.typing_text()
assert a.send_click("Name")
a.send_text("One")
assert a.update() && name == "One" && a.typing_text() && b.typing_text()
b.send_key("ctrl+z")
assert b.update() && name == "One" && other == ""
a.resize(360, 190)
assert a.snapshot().w == 320
assert a.update() && width == 360 && a.focused() && left_count == 1
alias.resize(360, 190)
let passes = left_passes;
assert !a.dirty() && !a.update(99000) && passes == left_passes
assert a.wake_in() == 1000 && b.wake_in() == -1
assert !b.update(200000) && ticks == 0
assert a.update(1000) && ticks == 1 && left_count == 1
a.send_text("!")
assert a.update() && name == "One!"
a.send_focus(false)
a.send_text("X")
assert a.update() && !a.focused() && name == "One!" && b.focused()

// Reuse the same callback and matching ids. Growing and scrolling one tree
// cannot invalidate the other tree's slots or its retained description.
def many() -> void {
    ui.reduce_motion()
    ui.scroll(() => { for i in 0..200 { ui.text(f"row {i}") } })
}
let page = ui.surface(many, 160, 100);
let book = ui.surface(many, 160, 100);
assert page.update() && book.update()
let before = book.find("row 12");
assert before >= 0 && page.find("row 12") == before
page.send_scroll(60, 60, 0, 120)
assert page.update() && page.find("row 12") == before - 120
assert !book.update() && book.find("row 12") == before
book.send_move(60, 60)
book.send_wheel(60)
assert book.update() && book.find("row 12") == before - 60
assert page.find("row 12") == before - 120

// A nested update must restore the open container, cursor, theme and canvas commands.
let inside = ui.surface(() => { ui.dark(true); ui.text("Inner"); }, 60, 60);
let tapped = 0;
let outer = ui.surface(() => {
    ui.reduce_motion()
    ui.row(() => {
        ui.text("Before")
        inside.redraw()
        assert inside.update()
        assert !ui.theme.dark && ui.width() == 220
        if ui.button("After").clicked() { tapped++ }
    })
    ui.gles_texture(0, 140, 80, key: 19).accessible("Monitor")
}, 220, 120);
assert outer.update() && outer.find("Before") >= 0 && outer.find("Inner") < 0
assert outer.send_click("After") && outer.update() && tapped == 1
let r = outer.bounds(19)!;
assert r.w == 140 && r.h == 80 && r.y1 <= 120 && r.y1 < r.y + r.h
assert outer.accepts(19, r.x + 1, r.y + 1) && !outer.accepts(19, r.x + 1, r.y1)
outer.send_press(r.x + 2, r.y + 2)
assert outer.update() && outer.captured() && outer.focused()
outer.send_move(-100, -100)
assert outer.update() && outer.captured()
outer.send_release(-100, -100)
assert outer.update() && !outer.captured()

let enabled = true;
let pane = ui.surface(() => {
    if enabled { ui.gles_texture(0, 40, 30, key: 0).round(12) }
}, 90, 70);
assert pane.update() && pane.bounds(0)!.y == 20 && !pane.accepts(0, 20, 20)
pane.send_press(37, 37)
assert pane.update() && pane.captured()
enabled = false
pane.redraw()
assert pane.update() && !pane.captured() && !pane.focused() && !pane.bounds(0)

// A noninteractive HUD label over a texture. Children must not steal the
// hit either, even when they are opaque. A sibling still blocks input.
let through = false;
let hud = ui.surface(() => {
    ui.gles_texture(0, 140, 80, key: 3)
    let badge = ui.row(() => {
        ui.column(() => { ui.text("Paused").w(88).h(28) })
    }).at(4, 4).bg(0xffabbaac)
    if through { badge.pass_through() }
    ui.space(20).at(100, 4).w(20)
}, 140, 80, pad: 0, gap: 0);
assert hud.update() && !hud.accepts(3, 24, 14)
through = true
hud.redraw()
assert hud.update() && hud.accepts(3, 24, 14) && !hud.accepts(3, 110, 14)
hud.close()

let modal = ui.surface(() => {
    ui.reduce_motion()
    ui.dialog("Confirm", true, () => { ui.button("OK") })
}, 240, 140);
assert modal.update() && modal.focused()
modal.send_focus(false)
assert modal.update() && !modal.focused()
modal.send_focus(true)
assert modal.update() && modal.focused()

let picture = ui.surface(() => {
    ui.canvas(20, c => {
        c.rect(0.0, 0.0, 20.0, 20.0, 0xffff0000)
        inside.redraw()
        assert inside.update()
        c.rect(20.0, 0.0, 20.0, 20.0, 0xff0000ff)
    })
}, 40, 20, pad: 0);
assert picture.update()
let pixels = picture.snapshot();
assert pixels.pixel(10, 10) == 0xffff0000 && pixels.pixel(30, 10) == 0xff0000ff

// A background canvas uses the resolved layout and clips independently:
// children can still draw outside. Reuse one atlas entry across stamps.
let tile = img.create(15, 14)
tile.fill(0xff63341a)
let generation = 1
let paper = ui.surface(() => {
    ui.row(() => {
        ui.space(9).h(5).at(15, 3).bg(0xfffbc065)
    }).w(20).h(10).at(4, 4).backdrop(c => {
        assert c.width() == 20 && c.height() == 10
        c.blit(tile, -5, -1, generation)
        c.blit(tile, 10, -1, generation)
    })
    ui.text("Glade").serif().size(18).at(0, 16)
}, 86, 46, pad: 0)
assert paper.update() && paper.find("Glade") >= 0
let sheet = paper.snapshot()
assert sheet.pixel(4, 4) == 0xff63341a && sheet.pixel(23, 13) == 0xff63341a
assert sheet.pixel(3, 6) != 0xff63341a && sheet.pixel(24, 6) != 0xff63341a
assert sheet.pixel(20, 9) == 0xfffbc065 && sheet.pixel(26, 9) == 0xfffbc065
tile.fill(0xff372676)
generation++
paper.redraw()
assert paper.update() && paper.snapshot().pixel(4, 4) == 0xff372676
paper.close()

// The rounded face has its own metrics and atlas entries at the same size.
let soft = false
let heading = ui.surface(() => {
    let text = ui.text("Mallow").size(24)
    if soft { text.rounded() } else { text.bold() }
}, 128, 48, pad: 0)
assert heading.update()
let normal = heading.snapshot()
soft = true
heading.redraw()
assert heading.update()
let rounded = heading.snapshot()
let diff = 0
for y in 0..48 { for x in 0..128 { if normal.pixel(x, y) != rounded.pixel(x, y) { diff++ } } }
assert diff > 100
heading.close()

// The toast resolves its own face and icon when posted; the frame-end
// pass only replays the pending messages of the active surface.
let post = true
let notices = ui.surface(() => {
    ui.reduce_motion()
    if post { ui.toast("Saved"); ui.toast("Not saved", good: false); post = false }
}, 240, 160)
assert notices.update() && notices.find("Saved") >= 0 && notices.find("Not saved") >= 0
notices.redraw()
assert notices.update() && notices.find("Saved") >= 0
assert notices.update(3600000) && notices.find("Saved") < 0 && notices.find("Not saved") < 0
notices.close()

// Force the description to outgrow the initial box buffer. A child can
// temporarily occupy its container's slot until the retry.
let rows = ui.surface(() => {
    for i in 0..340 {
        ui.row(() => { ui.space(1).h(1) }).h(1).backdrop(c => {
            c.rect(0, 0, 8, 1, 0xff73442e)
        })
    }
}, 10, 340, pad: 0, gap: 0)
assert rows.update() && rows.snapshot().pixel(2, 339) == 0xff73442e
rows.close()

// The legacy window may have a description in progress and events queued.
ui.headless(300, 160)
let legacy = 0;
for i in 0..5 {
    if ui.frame() {
        ui.reduce_motion()
        if ui.button("Legacy").clicked() { legacy++ }
        let frames = ui.frames_drawn()
        b.redraw()
        assert b.update() && ui.frames_drawn() == frames
        assert ui.backend().starts_with("headless, ") && ui.width() == 300
        ui.text("Window")
    }
}
assert ui.frames_drawn() > 0 && ui.send_click("Legacy")
b.send_text("other")
assert b.update() && other == "other"
for i in 0..6 { if ui.frame() { if ui.button("Legacy").clicked() { legacy++ } ui.text("Window") } }
assert legacy == 1 && ui.find("Window") >= 0 && a.find("Window") < 0
alias.close()
assert !a.dirty() && !a.update() && a.find("Add") == -1 && a.snapshot().w == 0
assert b.find("Add") >= 0
println("ui surfaces: all pass")
