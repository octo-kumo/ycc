// std/ui, the way people use a window: clicks, typing, menus, dialogs, keys, in a headless one.
import std.ui;
let fails = 0;
def ck(name: str, ok: bool) { if !ok { fails++; println("FAIL ", name) } }
let count = 0; let name = ""; let on = false; let lang = 0; let ask = false; let done = 0; let picked = ""; let vol = 0; let tab = 0; let area = ""; let sent = ""; let right = 0; let dbl = 0; let cells = 0; let hot = false; let show = true;
def view() {
    ui.text(f"count {count}")
    if ui.button("Add").clicked() { count++ }
    ui.button("More").menu(() => {
        if ui.item("Copy").clicked() { picked = "copy" }
        if ui.item("Paste").clicked() { picked = "paste" }
    })
    name = ui.input(name, hint: "Your name")
    if ui.last().submitted() { sent = name; name = "" }
    area = ui.textarea(area, hint: "Notes")
    on = ui.toggle("Wi-Fi", on)
    lang = ui.select(lang, ["English", "Deutsch", "Yoruba"])
    tab = ui.tabs(tab, ["Day", "Week"])
    vol = ui.slider(vol, 0, 100)
    if ui.button("Ask").clicked() { ask = true }
    ask = ui.dialog("Sure?", ask, () => { if ui.button("Yes").clicked() { done++; ui.close() } })
    let t = ui.text("target")
    if t.right_clicked() { right++ }
    if t.double_clicked() { dbl++ }
    hot = t.hovered()
    if ui.key("ctrl+k") { count = 100 }
    if show { ui.row(() => { let n = ui.state(5); if ui.button("Bump").clicked() { n.set(n.get() + 1) }; cells = n.get() }) }
}
def step() { for i in 0..40 { if ui.frame() { view() } if ui.idle() && i > 2 { break } } }
ui.headless(500, 640);
step();
ck("find", ui.find("count 0") >= 0);
ck("click add", ui.send_click("Add")); step(); ck("count 1", count == 1); ck("text follows", ui.find("count 1") >= 0);
ui.send_click("Add"); ui.send_click("Add"); step(); ck("count 3", count == 3);
ui.send_click("More"); step(); ck("menu open", ui.find("Copy") >= 0);
ui.send_click("Copy"); step(); ck("menu picked", picked == "copy"); ck("menu closed", ui.find("Copy") < 0);
ui.send_click("More"); step(); ui.send_key("escape"); step(); ck("menu esc", ui.find("Copy") < 0);
ui.send_click("More"); step(); ui.send_click("count 3"); step(); ck("menu outside", ui.find("Copy") < 0);
ui.send_click("Your name"); ui.send_text("Zoë Q"); step(); ck("typed " + name, name == "Zoë Q");
ui.send_key("backspace"); ui.send_key("backspace"); ui.send_key("backspace"); step(); ck("erase", name == "Zo");
ui.send_key("ctrl+z"); step(); ck("undo " + name, name == "Zoë Q");
ui.send_key("ctrl+a"); ui.send_key("ctrl+c"); ui.send_key("end"); ui.send_key("ctrl+v"); step(); ck("paste " + name, name == "Zoë QZoë Q");
ui.send_key("home"); ui.send_key("ctrl+delete"); step(); ck("word delete [" + name + "]", name == " QZoë Q");
ui.send_key("enter"); step(); ck("submit", sent == " QZoë Q" && name == "");
ui.send_click("Notes"); ui.send_text("one"); ui.send_key("enter"); ui.send_text("two"); ui.send_key("up"); ui.send_text("!"); step(); ck("lines [" + area + "]", area == "one!\ntwo");
ui.send_click("Wi-Fi"); step(); ck("toggle", on);
ui.send_click("English"); step(); ui.send_click("Yoruba"); step(); ck("select", lang == 2);
ui.send_click("Week"); step(); ck("tabs", tab == 1);
ui.send_click("Ask"); step(); ck("dialog open", ui.find("Sure?") >= 0);
ui.send_click("Add"); step(); ck("modal blocks", count == 3 && !ask);
ui.send_click("Ask"); step(); ui.send_click("Yes"); step(); ck("dialog yes", done == 1 && !ask);
let at = ui.find("target"); ui.send_press(at >> 32, at & 0xffff, right: true); step(); ck("right click", right > 0);
ui.send_click("target"); ui.send_click("target"); step(); ck("double click", dbl == 1); ck("hover", hot);
ui.send_key("ctrl+k"); step(); ck("hotkey", count == 100);
ui.send_click("Bump"); step(); ck("state cell", cells == 6);
show = false; ui.redraw(); step(); show = true; ui.redraw(); step(); ck(f"state forgotten {cells}", cells == 5);
ui.send_click("count 100"); ui.send_key("tab"); step(); ui.send_key("space"); step(); ck("tab + space", count == 101);

// what the wheel, the tab key and a drag do
def tall() { ui.scroll(() => { for i in 0..60 { ui.text(f"line {i}") } }) }
def run_tall() { for i in 0..60 { if ui.frame() { tall() } } }
run_tall();
let y0 = ui.find("line 12") & 0xffff;
ui.send_move(200, 200); ui.send_wheel(120); run_tall();
ck("wheel", y0 - (ui.find("line 12") & 0xffff) == 120);
let level = 0;
def one() { level = ui.slider(level, 0, 100) }
def run_one() { for i in 0..6 { if ui.frame() { one() } } }
run_one(); ui.send_press(30, 30); run_one(); ui.send_move(250, 200); run_one(); ui.send_release(250, 200); run_one();
ck(f"drag {level}", level == 50);
let part = 0.25;
def fine() { part = ui.slider(part, 0.0, 1.0) }
def run_fine() { for i in 0..6 { if ui.frame() { fine() } } }
run_fine(); ui.send_press(30, 30); run_fine(); ui.send_move(250, 200); run_fine(); ui.send_release(250, 200); run_fine();
ck(f"drag {part}", part > 0.49 && part < 0.51);

// dragging an element onto another, a click on the same element, and Escape
let got = -1;
let taps = 0;
let glow = 0.0;
def pair() {
    if ui.button("Parcel").drag(7).clicked() { taps++ }
    let bin = ui.column(() => { ui.text("Bin") }).w(200).h(100);
    let v = bin.dropped();
    if v >= 0 { got = v }
    glow = ui.smooth(ui.dragging() >= 0 ? 1.0 : 0.0)
}
def run_pair(n: long) { for i in 0..n { if ui.frame() { pair() } } }
run_pair(4);
let a = ui.find("Parcel");
let ax = a >> 32;
let ay = a & 0xffff;
let b = ui.find("Bin");
let bx = b >> 32;
let by = b & 0xffff;
ui.send_press(ax, ay); run_pair(2); ui.send_move(ax + 2, ay); run_pair(2);
ck("no drag yet", ui.dragging() == -1);
ui.send_move(bx, by); run_pair(3);
ck("dragging", ui.dragging() == 7 && got == -1);
ck(f"smooth on its way {glow}", glow > 0.05 && glow < 0.95);
run_pair(60);
ck(f"smooth arrives {glow}", glow == 1.0);
ui.send_release(bx, by); run_pair(4);
ck(f"dropped {got}", got == 7 && ui.dragging() == -1 && taps == 0);
got = -1;
ui.send_click("Parcel"); run_pair(4);
ck("still clicks", taps == 1 && got == -1);
ui.send_press(ax, ay); run_pair(2); ui.send_move(bx, by); run_pair(2); ui.send_key("escape"); run_pair(2); ui.send_release(bx, by); run_pair(4);
ck("escape cancels", got == -1 && ui.dragging() == -1 && taps == 1);

println(fails == 0 ? "ui: all pass" : f"ui: {fails} failed");
exit(fails == 0 ? 0 : 1);
