// Nothing piles up: thousands of frames of typing, menus, lists, charts and toasts
// leave exactly as many live blocks as there were.
import std.memstat;
import std.ui;

let name = "";
let sel = 0;
def busy(k: long) {
    ui.title(f"Frame {k}")
    name = ui.input(name, hint: "type")
    ui.button("Menu").menu(() => { ui.item("One"); ui.item("Two") }).tip("A tip")
    sel = ui.select(sel, ["a", "b", "c"])
    ui.list(500, 24, i => { ui.text(f"row {i} of {k}") }).h(200)
    ui.plot([1.0, 4.0, 2.0, 5.0], high: 60)
    if ui.button("Say").clicked() { ui.toast(f"Hello {k}") }
    if k / 100 % 2 == 0 { ui.card(() => { let n = ui.state(k); ui.text(f"{n.get()}") }, key: k / 100) }
}
def soak(from: long, to: long) {
    for k in from..to {
        let m = k % 40;
        if m == 3 { ui.send_click("Menu") }
        if m == 9 { ui.send_click("Two") }
        if m == 12 { ui.send_click("type") }
        if m == 14 { ui.send_text("héllo") }
        if m == 20 { ui.send_key("ctrl+a") }
        if m == 21 { ui.send_key("delete") }
        if m == 25 { ui.send_click("Say") }
        if m == 30 { ui.send_wheel(100) }
        if ui.frame() { busy(k) }
    }
}
def blocks() -> long { memstat.census()[memstat.C_LIVE_BLOCKS] }
def bytes() -> long { memstat.census()[memstat.C_LIVE_BYTES] }

ui.headless(900, 700);
// the first round grows the buffers to the size this window needs; every later one ends
// at the same point of the script, so it must end with the same memory
let live = [0, 0, 0];
let held = [0, 0, 0];
for r in 0..3 {
    soak(r * 8000, r * 8000 + 8000);
    live[r] = blocks();
    held[r] = bytes();
}
println(f"leak: live blocks {live[0]}, {live[1]}, {live[2]} and bytes {held[0]}, {held[1]}, {held[2]} after 8000, 16000 and 24000 frames; {memstat.rss_kb() / 1024} MB resident");
exit(live[1] == live[2] && held[1] == held[2] ? 0 : 1);
