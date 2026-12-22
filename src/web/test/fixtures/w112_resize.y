// W6 (scope 3): fit mode's ResizeObserver delivers Resize.
//
// The initial page/window size negotiation is drained first; the resize the
// test cares about is the stage changing size after that, so a host that also
// sends the opening Resize (or an overlay that asks gui.size) does not
// change what this checks.
import gui;

print("start\n");
region {
    let ww = gui.open("w112 resize", 320, 200);
    if (ww == none) { print("no window\n"); exit(1); };
    let w = unwrap(ww);
    while (w.poll() != none) { };
    let baseW = w.width;
    let baseH = w.height;
    print("size " + baseW as str + " " + baseH as str + "\n");
    gui.clear(w, 0x203040);
    gui.present_all(w);
    let seen = false;
    let idle = 0;
    while (!seen && idle < 200) {
        if let some(ev) = w.poll() {
            idle = 0;
            if let gui.Resize r = ev {
                if (r.width != baseW || r.height != baseH) {
                    print("resize " + r.width as str + " " + r.height as str + "\n");
                    seen = true;
                };
            };
        } else {
            idle += 1;
            gui.wait(w, 20);
        };
    };
    print("final " + w.width as str + " " + w.height as str + "\n");
    gui.close(w);
};
print("done\n");
