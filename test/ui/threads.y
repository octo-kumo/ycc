// Frames on the GPU, if there is one, while a thread allocates: the C library's thread
// pointer must never be in place when Y code runs, and a call into the driver must not
// hold up a collection. su_gui.y builds it with --gc=stress.
import std.ui;

let made: [str] = [];
let m = mutex();
let ready = sem(0);
let stop = sem(0);
let t = spawn {
    let n = 0;
    while !wait_for(stop, 0) {
        let xs: [str] = [];
        for i in 0..2000 { xs += "row " + i as str }
        lock m {
            made += xs[7] + n as str;
            if len(made) > 20 { made.shift() }
        }
        n++;
        if n == 1 { post ready; }
    }
    n
};
ui.headless(600, 500);
// Even a fast headless run must draw rows published by the worker.
wait ready;
for k in 0..300 {
    if ui.frame() {
        ui.title(f"Frame {k}")
        lock m { for s in made { ui.text(s) } }
        ui.redraw()
    }
}
post stop;
println(ui.frames_drawn() >= 299, " ", (join t) > 0);
