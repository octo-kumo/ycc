// A to-do list. The program's own list is the state; the window only shows it.
import std.ui;

type Task = { text: str, done: bool };

let tasks: [Task] = [
    { text: "Water the plants", done: true },
    { text: "Write to grandmother", done: false },
    { text: "Fix the kitchen tap", done: false },
];
let draft = "";
let show = 0;               // 0 all, 1 to do, 2 done

// One line of the list. True when its bin was clicked.
def line(t: Task, i: long) -> bool {
    let gone = false;
    let row = ui.row(() => {
        t.done = ui.checkbox("", t.done)
        ui.text(t.text).color(t.done ? ui.theme.faint : ui.theme.text).strike(t.done).grow()
        gone = ui.icon_button("trash-2", 28).faint().tip("Remove").clicked()
    }, key: i).pad(12, 7).round(10).hover();
    if row.double_clicked() { t.done = !t.done }
    gone
}

ui.window("To do", 460, 620, pad: 24);
while ui.frame() {
    ui.row(() => {
        ui.title("To do")
        ui.spacer()
        ui.badge(f"{len(tasks.filter(t => !t.done))} left")
    })
    let add = false;
    ui.row(() => {
        draft = ui.input(draft, hint: "What needs doing?", icon: "plus")
        add = ui.last().autofocus().submitted()
        if ui.button("Add").primary().disabled(draft == "").clicked() { add = true }
    })
    show = ui.tabs(show, ["All", "To do", "Done"])
    let gone = -1;
    ui.scroll(() => {
        for i in 0..len(tasks) {
            if (show == 0 || tasks[i].done == (show == 2)) && line(tasks[i], i) { gone = i }
        }
        if len(tasks) == 0 { ui.text("Nothing to do. Enjoy the day!").muted().center().pad(0, 40) }
    }).gap(2)

    if add && draft != "" { tasks += { text: draft, done: false }; draft = "" }
    if gone >= 0 { tasks.remove(gone) }
}
