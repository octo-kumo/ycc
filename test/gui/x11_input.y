// What a person does at an X window comes back as events: typed text (with shift and a
// control key), keys that are not text, a click, a drag, the wheel, a resize by the server,
// and the close button (WM_DELETE_WINDOW). ytest gui plays the person with xdotool and holds
// this program's output to x11_input.expected.
import gui;
import echo from "./input.y";

let w = gui.open("ytest gui x11 input", 320, 200);
if (w == none) {
    println("no window");
    exit(1);
};
echo.trace(w!);
