// w021: the host's scripted events become the same gui events the X11 path
// produces. ytest feeds w021_gui_keys.events (--events=...) on the virtual
// display; the output is test/gui/x11_input.expected, produced by the same
// program against Xvfb in the gui suite.
import gui;
import echo from "../gui/input.y";

let w = gui.open("ytest web gui keys", 320, 200);
if (w == none) {
    println("no window");
    exit(1);
};
echo.trace(w!);
