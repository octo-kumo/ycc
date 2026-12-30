// Stateful pages, focus scopes, composite controls and a virtual grid.
import std.ui;

let failed = 0;
def expect(ok: bool, name: str) { if !ok { println("FAIL ", name); failed++ } }
let app = new ui.App();
let more = false;
let nested = false;
let confirmed = 0;
let shortcut = 0;
let on = false;
let disabled = 0;
let query = "";
let suggestion = "";
let part = 0;
let section = -1;
let path = -1;
let row = -1;
let applied = 0;
let calls = 0;
let first = -1;
let last = -1;
let glow = 0.0;
let side = 180;
let at = -1;
let options = ["Oslo", "Orlando", "Kyoto"];

def settings() {
    app.input("draft", "Draft")
    app.toggle("net", "Network")
    app.tabs("Mode", ["Write", "Read", "Share"])
    app.slider("Offset", -8, 8, -3)
    app.select("Location", options)
    app.disclosure("details", "Details", () => { app.checkbox("debug", "Debug logs") })
    if ui.button("Continue").clicked() { app.navigate("results") }
    if ui.button("Review").clicked() { more = true }
    if ui.key("ctrl+k") { shortcut++ }
    more = ui.dialog("Confirm", more, () => {
        if ui.button("Unavailable").disabled().clicked() { disabled++ }
        if ui.button("Check").clicked() { nested = true }
        if ui.button("Cancel").clicked() { ui.close() }
        nested = ui.dialog("Final check", nested, () => {
            if ui.button("Accept").clicked() { confirmed++; ui.close() }
        })
    })
    ui.button("Actions").menu(() => {
        if ui.item("Save").clicked() { at = 0 }
        if ui.item("Skip").disabled().clicked() { disabled++ }
        if ui.item("Discard").clicked() { at = 2 }
    })
}

def results() {
    let crumb = ui.breadcrumbs(["Home", "Folder", "Results"]);
    if crumb >= 0 { path = crumb }
    query = ui.search(query, "Filter")
    suggestion = ui.autocomplete(suggestion, options, "Choose")
    section = ui.accordion(section, ["Facts", "History"], i => { ui.text(i == 0 ? "Facts open" : "History open") })
    part = ui.pagination(part, 9)
    on = ui.chip("Recently used", on)
    glow = ui.smooth(on ? 1.0 : 0.0)
    ui.skeleton()
    ui.row(() => {
        ui.text("Left").w(side)
        side = ui.split(side, least: 90, most: 240)
        ui.last().accessible("Sidebar width")
        ui.text("Right").grow()
    }).h(45)
    if ui.button("Back").clicked() { app.back() }
}

def grid() {
    calls = 0
    first = -1
    row = ui.table(["Name", "State"], 100000, (i, col) => {
        if first < 0 { first = i }
        last = i
        calls++
        col == 0 ? f"job {i}" : "Done"
    }, row)
    ui.last().h(260)
    if ui.button("Apply").clicked() { applied++ }
}

def step() { for i in 0..10 { if ui.frame() { app.view() } } }
def click(s: str) { expect(ui.send_click(s), "find " + s); step() }
def key(s: str) { ui.send_key(s); step() }

ui.headless(620, 760)
ui.reduce_motion()
ui.high_contrast()
app.page("settings", settings)
app.page("results", results)
app.page("grid", grid)
step()
expect(!app.navigate("missing") && app.route() == "settings" && !app.back(), "initial route")
click("Draft"); ui.send_text("Ada"); step()
click("Network"); click("Read"); key("right"); expect(app.get("Mode") == 2, "tab arrows")
key("home"); expect(app.get("Mode") == 0, "tab home")
key("tab"); key("left"); expect(app.get("Offset") == -4, "one tab stop, signed slider step")
key("end"); expect(app.get("Offset") == 8, "slider end")
key("tab"); key("down"); expect(app.get("Location") == 1, "select down")
key("enter"); key("end"); key("enter"); expect(app.get("Location") == 2, "choose last option")
key("enter"); key("tab"); expect(ui.find("Oslo") < 0 && app.get("Location") == 2, "tab dismisses list without changing selection")
click("Details"); click("Debug logs"); click("Continue")
expect(app.route() == "results" && ui.find("Debug logs") < 0, "unmounted page")
click("Folder"); expect(path == 1, "breadcrumb")
click("Filter"); ui.send_text("Tea"); step(); click("Clear search"); expect(query == "", "named icon clears")
ui.send_text("Rice"); step(); expect(query == "Rice", "clear restores focus"); key("escape"); expect(query == "", "escape clears")
click("Choose"); ui.send_text("O"); step(); key("down"); key("enter"); expect(suggestion == "Orlando", "accept suggestion")
click("Facts"); click("History"); expect(section == 1 && ui.find("Facts open") < 0 && ui.find("History open") >= 0, "accordion switches")
key("left"); expect(section == -1, "collapse")
click("Previous page"); expect(part == 0, "previous disabled")
click("Next page"); expect(part == 1, "next page")
click("9"); click("Next page"); expect(part == 8, "last page")
click("Recently used"); expect(on && glow == 1.0 && ui.idle(), "no motion or placeholder frames")
click("Sidebar width"); key("left"); expect(side == 172, "keyboard resize")
key("end"); key("right"); expect(side == 240, "split maximum")
key("home"); expect(side == 90, "split minimum")
click("Back"); expect(app.get("debug") == 1 && app.get("net") == 1 && app.value("draft") == "Ada" && ui.find("Debug logs") >= 0, "page state")
click("Review"); key("ctrl+k"); expect(shortcut == 0, "modal owns shortcuts")
key("enter"); expect(more && nested && disabled == 0, "focus first enabled")
key("shift+tab"); key("enter"); expect(more && !nested && confirmed == 1, "nested focus trap")
key("enter"); expect(nested, "restore inner opener"); key("escape"); key("escape"); expect(!more && !nested, "escape one layer at a time")
key("enter"); expect(more, "restore outer opener"); key("escape")
click("Actions"); key("down"); key("enter"); expect(at == 2 && disabled == 0, "skip disabled menu item")
app.reset("draft"); step(); expect(app.value("draft") == "" && app.get("net") == 1, "reset one name")
app.set_text("draft", "Again"); app.clear(); step(); expect(app.value("draft") == "" && app.get("net") == 0, "clear values only")
app.navigate("grid"); step(); expect(first == 0 && calls > 0 && calls < 30, "virtualized first rows")
key("tab"); key("down"); expect(row == 1, "tab enters unselected grid at first row")
click("job 1"); key("down"); expect(row == 2, "grid selects next")
key("tab"); key("enter"); expect(applied == 1 && row == 2, "tab leaves virtual grid")
key("shift+tab"); key("down"); expect(row == 3, "return to selected row")
key("end"); expect(row == 99999 && last == row && calls < 30, "grid jumps to end")
key("home"); expect(row == 0 && first == row && calls < 30, "grid returns to start")
if failed > 0 { exit(1) }
println("ui state: all pass")
