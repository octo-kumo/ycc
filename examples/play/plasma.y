// A window of pixels. Move the mouse over it, drag a corner, press Escape.
import std.img;
import std.math;
import std.ui;

const W = 480;
const H = 320;

let im = img.create(W, H);
let wave: [long] = range(256).map(i => (math.sin(i as float * 0.0245437) * 127.0) as long + 128);
let ver = 0;

ui.window("Plasma", W, H, pad: 0);
while ui.frame() {
    if ui.key("escape") { ui.quit(); }
    let mx = ui.pointer_x();
    let my = ui.pointer_y();
    let t = clock_us() / 20000;
    let p = im.px;
    let at = 0;
    for y in 0..H {
        let row = wave[(y + t) & 255] + wave[(y * 2 + my) & 255];
        for x in 0..W {
            let v = row + wave[(x + t * 2) & 255] + wave[((x + y) / 2 + mx) & 255];
            p[at] = wave[(v / 2) & 255] as byte;
            p[at + 1] = wave[(v / 3 + 85) & 255] as byte;
            p[at + 2] = wave[(v / 4 + 170) & 255] as byte;
            p[at + 3] = 255;
            at += 4;
        }
    }
    ver += 1;
    ui.bitmap(im, ui.width(), ui.height(), version: ver);
    ui.redraw();
}
