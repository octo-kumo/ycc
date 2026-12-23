// A task board: drag the cards between the columns.
import std.ui;

let what = ["Sketch the logo", "Order more tea", "Answer the bank", "Plan the garden", "Book the train", "Read chapter three", "Call the plumber"];
let tag = ["Design", "Home", "Money", "Home", "Travel", "Study", "Home"];
let place = [0, 0, 1, 1, 1, 2, 2];
let LANES = ["To do", "Doing", "Done"];
let TINTS = [0xff6366f1, 0xfff59e0b, 0xff10b981];

def ticket(i: long) {
    ui.column(() => {
        ui.text(what[i]).medium()
        ui.row(() => {
            ui.badge(tag[i], TINTS[len(tag[i]) % 3])
            ui.spacer()
            ui.avatar(i % 2 == 0 ? "Ada Lovelace" : "Alan Turing", 22)
        })
    }, key: i).pad(14, 12).gap(10).round(10).bg(ui.theme.surface).border().shadow(1).drag(i)
}

def lane(k: long) {
    let n = 0;
    for p in place { if p == k { n++ } }
    let box = ui.column(() => {
        ui.row(() => {
            ui.column(() => {}).w(8).h(8).circle().bg(TINTS[k])
            ui.label(LANES[k])
            ui.text(f"{n}").faint()
        }).pad(4, 2)
        for i in 0..len(place) { if place[i] == k { ticket(i) } }
    }, key: k).pad(12).gap(10).round(14).grow().tall();
    // the lane under the pointer warms up while a card is on its way
    let near = ui.smooth(ui.dragging() >= 0 && box.hovered() ? 1.0 : 0.0, key: k);
    box.bg(ui.lerp(ui.theme.sunken, TINTS[k], (near * 18.0) as long))
    let i = box.dropped();
    if i >= 0 { place[i] = k }
}

ui.window("Board", 860, 560, pad: 24, gap: 16);
while ui.frame() {
    ui.row(() => { ui.title("This week"); ui.spacer(); ui.text("Drag the cards").muted() })
    ui.row(() => { for k in 0..3 { lane(k) } }).grow().gap(14).items(ui.STRETCH)
}
