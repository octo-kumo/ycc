// A window of pixels. Move the mouse over it, drag a corner, press Escape.
import std.gui;
import std.math;

let win = gui.open("Plasma", 480, 320);
if win == none { println("No display here."); exit(1) }
let w = win!;

let wave: [long] = range(256).map(i => (math.sin(i as float * 0.0245437) * 127.0) as long + 128);
let mx = 240;
let my = 160;

while w.alive {
    let more = true;
    while more {
        let e = w.poll();
        if e == none { more = false }
        else {
            match e! {
                gui.Move m => { mx = m.x; my = m.y; },
                gui.Key k => { if k.down && k.key == gui.K_ESC { w.close(); } },
                gui.Close _ => { w.close(); },
                _ => {}
            }
        }
    }
    if !w.alive { break }
    let t = clock_us() / 20000;
    let p = w.pixels;
    let at = 0;
    for y in 0..w.height {
        let row = wave[(y + t) & 255] + wave[(y * 2 + my) & 255];
        for x in 0..w.width {
            let v = row + wave[(x + t * 2) & 255] + wave[((x + y) / 2 + mx) & 255];
            p[at] = wave[(v / 2) & 255] as byte;
            p[at + 1] = wave[(v / 3 + 85) & 255] as byte;
            p[at + 2] = wave[(v / 4 + 170) & 255] as byte;
            at += 4;
        }
    }
    w.invalidate(0, 0, w.width, w.height);
    w.present();
    w.wait(16);
}
