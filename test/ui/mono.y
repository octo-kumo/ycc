// Exercise each selector as the first request for the rest of Mono.
import std.ui;
import std.utf8;

// Every Mono-only character in the bundled pair, including composites,
// the replacement character, and the exceptions for the icon face.
let rows: [str] = [];
for line in 0..8 {
    let s = "";
    for col in 0..20 { s += utf8.chr(0x2500 + line * 20 + col) }
    rows += s
}
let fallback = ui.surface(() => {
    ui.reduce_motion()
    // Hebrew Aleph must keep going past both built-in faces.
    ui.text("→" + utf8.chr(0xad) + utf8.chr(0x149) + utf8.chr(0xfffd) + utf8.chr(0x5d0)).size(24)
    for s in rows { ui.text(s).size(24) }
    ui.icon("not-an-icon")
    ui.icon("check").w(1).truncate()
}, 360, 360, pad: 0, gap: 0);
assert fallback.update()
if fallback.dirty() { assert fallback.update() }
let before = from_bytes(fallback.snapshot().px);
assert len(before) == 360 * 360 * 4

let selector = argv()[1];
let word = "WWWW";
let direct = ui.surface(() => {
    ui.reduce_motion()
    if selector == "button" { ui.button(word) }
    else if selector == "textarea" { ui.textarea(word, mono: true) }
    else { ui.text(word).mono() }
}, 200, 160, pad: 0);
assert direct.update()
let wide = from_bytes(direct.snapshot().px);
let where = direct.find(word);
word = "iiii"
direct.redraw()
assert direct.update() && where >= 0 && direct.find(word) == where
assert from_bytes(direct.snapshot().px) != wide
assert !fallback.dirty()
assert from_bytes(fallback.snapshot().px) == before

// Force fresh rasterization: old slots must not hide a missing outline.
let size = 240;
let fill = ui.surface(() => {
    ui.canvas(320, c => { c.text("MW", 0, 250, 0xff101010, size) })
}, 640, 320, pad: 0);
for i in 0..64 {
    size = 240 + i
    fill.redraw()
    assert fill.update()
    if fallback.dirty() { break }
}
assert fallback.dirty() && fallback.update()
assert from_bytes(fallback.snapshot().px) == before
assert direct.update() && direct.find(word) == where
fill.close()
direct.close()
fallback.close()
