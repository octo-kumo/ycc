// W6 w111_input: what the person does at the canvas comes back as gui events.
//
// The scripted sequence, the expected output and the event meanings are the
// native Xvfb run's (test/gui/x11_input.y and x11_input.expected, produced by
// ytest gui); the browser test dispatches the same keys, clicks, wheel and the
// page's close, and compares the program's echo byte for byte.
import gui;
import echo from "../../../../test/gui/input.y";

region {
    let w = gui.open("w111 input", 320, 200);
    if (w == none) { println("no window"); exit(1); };
    echo.trace(w!);
};
