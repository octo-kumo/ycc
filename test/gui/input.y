// X11, the web host and the browser replay the same input. Check the
// window's state at each transition, even when the backend delivered a batch.
import gui;

export { trace };

def trace(win: gui.Window) -> void {
    gui.clear(win, 0x202020);
    gui.present(win);
    println("ready");
    let idle = 0;
    let closed = false;
    while (!closed && idle < 300) {
        if let some(ev) = win.poll() {
            idle = 0;
            match ev {
                gui.Character c => println("char ", c.codepoint, " mods ", c.mods),
                gui.Key k => {
                    if (k.mods != win.mods) { println("stale modifiers"); };
                    if (k.down && k.key != gui.K_SHIFT && k.key != gui.K_CTRL) {
                        println(k.repeat ? "repeat " : "key ", k.key, " mods ", k.mods);
                    };
                    if (!k.down && k.key == gui.K_F1 + 1) { println("release ", k.key); };
                },
                gui.Button b => {
                    if (win.held(b.button) != b.down) { println("stale buttons"); };
                    println("button ", b.button, " ", b.down ? 1 : 0, " at ", b.x, ",", b.y);
                },
                gui.Move m => {
                    if ((m.buttons & gui.BTN_RIGHT) != 0) { println("drag ", win.buttons, " at ", m.x, ",", m.y); };
                },
                gui.Wheel s => println("wheel ", s.notches, " at ", s.x, ",", s.y),
                gui.Close => { println("close"); closed = true; },
                _ => { }
            };
        } else {
            idle += 1;
            gui.wait(win, 20);
        };
    };
    if (win.alive) { gui.close(win); };
    println("done");
};
