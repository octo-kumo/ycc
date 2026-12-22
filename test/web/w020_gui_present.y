// w020: gui.open on the web's virtual display, draw, present, read back what the
// host holds, verify it, and close. ytest runs this under the Node host with
// --display=320x200 (w020_gui_present.runflags); no events are needed.
import gui;

let w = gui.open("ytest web gui present", 320, 200);
if (w == none) {
    println("no window");
    exit(1);
};
let win = w!;
println("backend ", gui.backend_name(gui.backend(win)), " ", win.width, "x", win.height);
gui.clear(win, 0x102030);
gui.fill(win, 10, 20, 30, 40, 0xffffff);
gui.text(win, 2, 2, "web", 0xffcc00, 0x102030);
gui.present(win);
let sum = gui.checksum(win);
println("checksum ", sum);
let rb = gui.read_back(win);
if (rb == none) {
    println("no read back");
    exit(1);
};
let rsum = gui.checksum_of(rb!, win.width * win.height);
println("read back ", rsum);
println("same ", (rsum == sum) as str);
println("verify ", gui.verify_present(win) as str);
gui.close(win);
println("closed ", !win.alive as str, " ", win.web);
