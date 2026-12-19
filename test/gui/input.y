// X11, the web host and the browser replay the same input. Check the
// window's state at each transition, even when the backend delivered a batch.
import gui;

export { trace };

def trace(win: gui.Window) -> void {
    gui.clear(win, 0x202020);
    gui.present(win);
    print("ready");
    let idle = 0;
    let closed = false;
    while (!closed && idle < 300) {
        if let some(ev) = win.poll() {
            idle = 0;
            match ev {
                gui.Character c => print("char ", c.codepoint, " mods ", c.mods),
                gui.Key k => {
                    if (k.mods != win.mods) { print("stale modifiers"); };
                    if (k.down && k.key != gui.K_SHIFT && k.key != gui.K_CTRL) {
                        print(k.repeat ? "repeat " : "key ", k.key, " mods ", k.mods);
                    };
                    if (!k.down && k.key == gui.K_F1 + 1) { print("release ", k.key); };
                },
                gui.Button b => {
                    if (win.held(b.button) != b.down) { print("stale buttons"); };
                    print("button ", b.button, " ", b.down ? 1 : 0, " at ", b.x, ",", b.y);
                },
                gui.Move m => {
                    if ((m.buttons & gui.BTN_RIGHT) != 0) { print("drag ", win.buttons, " at ", m.x, ",", m.y); };
                },
                gui.Wheel s => print("wheel ", s.notches, " at ", s.x, ",", s.y),
                gui.Close => { print("close"); closed = true; },
                _ => { }
            };
        } else {
            idle += 1;
            gui.wait(win, 20);
        };
    };
    if (win.alive) { gui.close(win); };
    print("done");
};
