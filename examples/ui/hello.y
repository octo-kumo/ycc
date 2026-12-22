// The smallest program: a counter.
import std.ui;

let count = 0;
while ui.frame() {
    ui.title(f"Clicked {count} times")
    if ui.button("Click me").primary().clicked() { count++ }
}
