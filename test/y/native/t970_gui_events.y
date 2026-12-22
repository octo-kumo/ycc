// One batch: observe the state at each event, not the end of the batch.
import gui;

let w = gui.open_headless(4, 3);
let mods = gui.MOD_SHIFT | gui.MOD_CTRL;
let press: gui.Button = { x: 3, y: 2, button: gui.BTN_RIGHT, down: true };
let key: gui.Event = { key: 65, down: true, mods: mods, repeat: true };
w.inject({ gained: true });
w.inject(key);
gui.inject(w, { codepoint: 0x3bb, mods: mods });
w.inject(press);
w.inject({ x: -3, y: 4, buttons: gui.BTN_RIGHT });
w.inject({ x: -3, y: 4, button: gui.BTN_RIGHT, down: false });
w.inject({ x: 2, y: 1, notches: -2 });
w.inject({ width: 8, height: 6 });
w.inject({ x: 1, y: 2, width: 4, height: 3 });
w.inject({ width: 2, height: 1 });
w.inject({ gained: false });
w.inject({ close: true });
println("before ", w.width, "x", w.height, " mods ", w.mods, " held ", w.buttons);
while (true) {
    if let some(ev) = w.poll() {
        match ev {
            gui.Key k => println("key ", k.key, " down ", k.down, " mods ", k.mods, " repeat ", k.repeat),
            gui.Character c => println("char ", c.codepoint, " mods ", c.mods, " state ", w.mods),
            gui.Button b => println("button ", b.button, " down ", b.down, " at ", b.x, ",", b.y, " held ", w.buttons),
            gui.Move m => println("move ", m.x, ",", m.y, " drag ", (m.buttons & gui.BTN_RIGHT) != 0, " held ", w.buttons),
            gui.Wheel s => println("wheel ", s.notches, " at ", w.mx, ",", w.my),
            gui.Resize r => println("resize ", r.width, "x", r.height, " client ", w.width, "x", w.height, " black ", gui.pixel(w, r.width - 1, r.height - 1)),
            gui.Expose e => println("expose ", e.x, ",", e.y, " ", e.width, "x", e.height, " repainted ", w.dx0 == w.dx1),
            gui.Focus f => println("focus ", f.gained, " mods ", w.mods),
            gui.Close => println("close requested, alive ", w.alive)
        };
    } else { break; };
};
println("empty ", gui.poll(w) == none);

// Interleave writes with a partial drain. A release or close behind a long
// drag must not be silently discarded at a fixed queue capacity.
let ok = true;
for i in 0..160 { w.inject({ x: i, y: 2, buttons: gui.BTN_RIGHT }); };
for i in 0..100 {
    if let gui.Move m = w.poll()! { ok = ok && m.x == i; } else { ok = false; };
};
for i in 160..250 { w.inject({ x: i, y: 2, buttons: gui.BTN_RIGHT }); };
w.inject({ x: 250, y: 2, button: gui.BTN_RIGHT, down: false });
for i in 100..250 {
    if let gui.Move m = w.poll()! { ok = ok && m.x == i; } else { ok = false; };
};
ok = ok && w.held(gui.BTN_RIGHT) && !w.held(gui.BTN_MIDDLE);
if let gui.Button b = w.poll()! { ok = ok && !b.down && !w.held(b.button); } else { ok = false; };
println("long drag ", ok && w.poll() == none);
gui.close(w);
