// su_gui checks the embedded faces of this program as well as running it.
// U+2192 and U+2500 arrive at run time. Rounded lacks both: the arrow
// comes from Regular and the box-drawing line from Mono.
import std.ui;

let sample = argv()[1];
let size = 16;
let canvas = ui.surface(() => {
    ui.canvas(320, c => { c.text("M" + sample, 0, 250, 0xff101010, size) })
}, 640, 320, pad: 0);
assert canvas.update()

let soft = false;
def describe() -> void {
    ui.reduce_motion()
    ui.row(() => {
        let text = ui.text(sample).size(18)
        if soft { text.rounded() }
        ui.text("end")
    }).gap(0);
}
let label = ui.surface(describe, 200, 48, pad: 0);
assert label.update()
let end = label.find("end");
assert end >= 0
soft = true
label.redraw()
assert label.update() && label.find("end") == end && !label.dirty()

// Refill the shared atlas until it resets. Existing face tables and
// fallback metrics must survive while the stale description is rebuilt.
for i in 0..64 {
    size = 240 + i
    canvas.redraw()
    assert canvas.update()
    if label.dirty() { break }
}
assert label.dirty() && label.snapshot().w == 0
assert label.update() && label.find("end") == end
label.close()
canvas.close()

// The stored faces outlive the surface that first requested them.
let reopened = ui.surface(describe, 200, 48, pad: 0);
assert reopened.update() && reopened.find("end") == end
reopened.close()
