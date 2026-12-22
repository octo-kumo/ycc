// Frames on the GPU, if there is one, while a thread allocates: the C library's thread
// pointer must never be in place when Y code runs, and a call into the driver must not
// hold up a collection. su_gui.y builds it with --gc=stress.
import std.ui;

let made: [str] = [];
let m = mutex();
let stop = false;
let t = spawn {
    let n = 0;
    while !stop {
        let xs: [str] = [];
        for i in 0..2000 { xs += "row " + i as str }
        lock m {
            made += xs[7] + n as str;
            if len(made) > 20 { made.shift() }
        }
        n++
    }
    n
};
ui.headless(600, 500);
for k in 0..300 {
    if ui.frame() {
        ui.title(f"Frame {k}")
        lock m { for s in made { ui.text(s) } }
        ui.redraw()
    }
}
stop = true;
println(ui.frames_drawn() >= 299, " ", (join t) > 0);
