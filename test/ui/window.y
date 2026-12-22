// std/ui in a real X11 window: su_gui.y plays the person and compares what this prints.
import std.ui;

type Task = { text: str, done: bool };
let tasks: [Task] = [];
let draft = "";
let frames = 0;

ui.window("ytest ui", 400, 300, pad: 20);
while ui.frame() {
    draft = ui.input(draft, hint: "Task")
    if ui.last().autofocus().submitted() { tasks += { text: draft, done: false }; println("added ", draft); draft = "" }
    foreach (t in tasks) {
        let was = t.done;
        t.done = ui.checkbox(t.text, t.done)
        if t.done != was { println(t.done ? "done " : "undone ", t.text) }
    }
    if ui.key("ctrl+q") { ui.quit() }
    frames++;
    if frames == 3 { println("ready") }
}
println(len(tasks), " tasks");
