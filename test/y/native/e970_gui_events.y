// expect-error: has no field 'button' (match the member first)
import gui;
let w = gui.open_headless(1, 1);
if let some(event) = w.poll() { print(event.button); };
