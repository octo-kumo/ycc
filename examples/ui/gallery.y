// Every element there is, a page for each kind.
import std.ui;

let PAGES = ["Buttons", "Inputs", "Text", "Layout", "Overlays", "Charts", "Lists", "Canvas"];
let ICONS = ["mouse-pointer", "sliders-horizontal", "type", "layout-grid", "layers", "chart-line", "list", "pen"];
let page = 0;
let night = false;

// A titled panel, the way every page here shows things: a component is a function.
def panel(name: str, body: () -> void) { ui.card(() => { ui.label(name).muted(); body() }) }

// ---- buttons ----
let clicks = 0;
let starred = false;
def buttons() {
    panel("Kinds", () => {
        ui.row(() => {
            if ui.button("Primary").primary().clicked() { clicks++ }
            if ui.button("Default").clicked() { clicks++ }
            if ui.button("Ghost").ghost().clicked() { clicks++ }
            if ui.button("Danger").danger().clicked() { clicks++ }
            ui.button("Disabled").disabled()
        }).wrap()
        ui.caption(f"Clicked {clicks} times")
    })
    panel("Sizes and icons", () => {
        ui.row(() => {
            ui.button("Small", icon: "plus").small()
            ui.button("Medium", icon: "plus")
            ui.button("Large", icon: "plus").large().primary()
            if ui.icon_button("star").color(starred ? ui.theme.warn : ui.theme.muted).tip("Star it").clicked() { starred = !starred }
            ui.icon_button("share-2").tip("Share")
        }).wrap()
    })
    panel("Anything can be clicked", () => {
        ui.row(() => {
            for name in ["Ruby", "Jade", "Amber"] {
                let c = name == "Ruby" ? 0xffe11d48 : name == "Jade" ? 0xff059669 : 0xffd97706;
                let box = ui.column(() => { ui.icon("sparkles", 20); ui.text(name).medium() }).pad(22, 16).round(12).color(0xffffffff).center();
                box.gradient(ui.lerp(c, 0xffffffff, 25), c).shadow(box.hovered() ? 3 : 1)
                if box.clicked() { ui.toast(f"{name} it is") }
            }
        }).gap(12)
    })
}

// ---- inputs ----
let name = "";
let pass = "";
let about = "";
let news = true;
let wifi = true;
let size = 1;
let volume = 40;
let mix = 0.35;
let guests = 2;
let lang = 0;
let when = 1;
def inputs() {
    ui.tiles(300, () => {
        panel("Text", () => {
            name = ui.input(name, hint: "Name", icon: "user")
            pass = ui.input(pass, hint: "Password", icon: "lock", secret: true)
            about = ui.textarea(about, hint: "Tell us about yourself", rows: 4)
        })
        panel("Choices", () => {
            news = ui.checkbox("Send me the newsletter", news)
            wifi = ui.toggle("Wi-Fi", wifi)
            ui.row(() => {
                size = ui.radio("Small", size, 0)
                size = ui.radio("Medium", size, 1)
                size = ui.radio("Large", size, 2)
            }).gap(16)
            lang = ui.select(lang, ["English", "Deutsch", "Yorùbá", "Español"])
            when = ui.tabs(when, ["Day", "Week", "Month"])
        })
        panel("Numbers", () => {
            ui.row(() => { ui.icon("volume-2").muted(); volume = ui.slider(volume, 0, 100); ui.text(f"{volume}").muted().w(34) })
            ui.row(() => { ui.icon("sun").muted(); mix = ui.slider(mix, 0.0, 1.0); ui.text(f"{mix:.2f}").muted().w(34) })
            ui.row(() => { ui.text("Guests"); ui.spacer(); guests = ui.number(guests, 1, 9) })
        })
        panel("Progress", () => {
            ui.progress(mix)
            ui.progress(0.8, ui.theme.good)
            ui.row(() => { ui.spinner(); ui.text("Working on it").muted() })
        })
    })
}

// ---- text ----
def words() {
    panel("Styles", () => {
        ui.title("Title")
        ui.heading("Heading")
        ui.text("Text wraps to the width there is. The quick brown fox jumps over the lazy dog, and then, since there is room for another line or two, it does so again.")
        ui.caption("Caption")
        ui.row(() => {
            ui.text("Medium").medium()
            ui.text("Bold").bold()
            ui.text("Italic").italic()
            ui.text("Underlined").underline()
            ui.text("Struck").strike()
            ui.text("Mono").mono()
            ui.link("Link")
        }).gap(16)
        ui.text("One line only: whatever does not fit is cut short with an ellipsis, however long the sentence may turn out to be in the end.").truncate()
    })
    panel("Bits", () => {
        ui.row(() => {
            ui.badge("New")
            ui.badge("Paid", ui.theme.good)
            ui.badge("Late", ui.theme.bad)
            ui.code("ui.text(\"hi\")")
            ui.kbd("Ctrl")
            ui.kbd("K")
            for who in ["Ada Lovelace", "Kurt Gödel", "Emmy Noether"] { ui.avatar(who, 28) }
        }).wrap()
        ui.row(() => { for i in ["heart", "rocket", "cloud", "coffee", "leaf", "moon", "zap", "bug", "gift", "compass"] { ui.icon(i, 20).muted() } }).gap(14)
    })
}

// ---- layout ----
let side = 180;
def block(s: str, tint: long) -> ui.El { ui.text(s).size(12).medium().nowrap().center().pad(12, 10).round(8).bg(ui.opacity(tint, 22)) }
def layout() {
    panel("Rows share space by weight", () => {
        ui.row(() => { block("fixed", 0xff6366f1).w(90); block("grow", 0xff0ea5e9).grow(); block("grow(2)", 0xff10b981).grow(2) })
        ui.row(() => { block("left", 0xff6366f1); ui.spacer(); block("right", 0xff6366f1) })
        ui.row(() => { block("a", 0xfff59e0b); block("b", 0xfff59e0b); block("c", 0xfff59e0b) }).between()
    })
    panel("Tiles: as many columns as fit", () => { ui.tiles(120, () => { for i in 0..7 { block(f"{i + 1}", 0xffec4899) } }) })
    panel("Drag the divider", () => {
        ui.row(() => {
            block("sidebar", 0xff8b5cf6).w(side).align(ui.STRETCH)
            side = ui.split(side, least: 90, most: 420)
            block("content", 0xff14b8a6).grow().align(ui.STRETCH)
        }).h(90).gap(6)
    })
    panel("On top of one another", () => {
        ui.stack(() => {
            ui.column(() => {}).h(80).wide().round(10).gradient(0xff6366f1, 0xffec4899, across: true)
            ui.text("Centred").bold().color(0xffffffff)
            ui.badge("Pinned", 0xffffffff).at(-10, 10)
        }).center()
    })
}

// ---- overlays ----
let asking = false;
let open = false;
let picked = "nothing yet";
def overlays() {
    panel("Menus", () => {
        ui.row(() => {
            ui.button("Menu", icon: "menu").menu(() => {
                if ui.item("Copy", icon: "copy", hint: "Ctrl+C").clicked() { picked = "Copy" }
                if ui.item("Rename", icon: "pencil").clicked() { picked = "Rename" }
                ui.separator()
                if ui.item("Delete", icon: "trash-2").color(ui.theme.bad).clicked() { picked = "Delete" }
            })
            if ui.button("Popup").clicked() { open = !open }
            open = ui.popup(open, () => {
                ui.heading("A popup")
                ui.text("Holds anything. Click elsewhere to close it.").muted().max_w(200)
                wifi = ui.toggle("Wi-Fi", wifi)
            })
            ui.button("Hover me").tip("A tip explains what a thing is for")
        })
        ui.text("Right-click here").muted().center().pad(0, 22).round(10).border().context_menu(() => {
            if ui.item("Back", icon: "arrow-left").clicked() { picked = "Back" }
            if ui.item("Reload", icon: "refresh-cw").clicked() { picked = "Reload" }
        })
        ui.caption(f"Picked: {picked}")
    })
    panel("Dialogs and toasts", () => {
        ui.row(() => {
            if ui.button("Delete project", icon: "trash-2").danger().clicked() { asking = true }
            if ui.button("Good news").clicked() { ui.toast("Your changes were saved") }
            if ui.button("Bad news").clicked() { ui.toast("The disk is full", good: false) }
        })
    })
    asking = ui.dialog("Delete this project?", asking, () => {
        ui.text("Its files and history will be gone for good.").muted()
        ui.row(() => {
            ui.spacer()
            if ui.button("Cancel").clicked() { ui.close() }
            if ui.button("Delete").danger().clicked() { ui.toast("Project deleted"); ui.close() }
        })
    })
}

// ---- charts ----
let sales = [12.0, 18.0, 15.0, 26.0, 22.0, 31.0, 38.0, 35.0, 46.0, 41.0, 52.0];
let hours = [4.0, 6.5, 5.0, 8.0, 7.0, 3.0, 2.0];
def charts() {
    panel("plot", () => { ui.plot(sales, high: 190) })
    ui.tiles(300, () => {
        panel("bars", () => { ui.bars(hours, ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], high: 150, color: 0xff0ea5e9) })
        panel("plot, no fill", () => { ui.plot(hours, high: 150, color: 0xfff43f5e, fill: false) })
    })
}

// ---- lists ----
let chosen = -1;
def lists() {
    ui.text("A hundred thousand rows, and only those in view are described.").muted()
    ui.card(() => {
        ui.list(100000, 40, i => {
            let line = ui.row(() => {
                ui.text(f"{i + 1}").faint().w(64)
                ui.avatar(i % 3 == 0 ? "Ada Byron" : i % 3 == 1 ? "Alan Turing" : "Grace Hopper", 24)
                ui.text(f"Record number {i + 1}").grow()
                if i % 7 == 0 { ui.badge("Pinned") }
            }).pad(10, 0).grow().tall().round(8).hover().gap(12);
            if i == chosen { line.bg(ui.opacity(ui.theme.accent, 14)) }
            if line.clicked() { chosen = i }
        })
    }).pad(6).grow()
}

// ---- canvas ----
let turn = 0.0;
def drawing() {
    panel("Your own pictures, animated", () => {
        ui.canvas(320, c => {
            let w = c.width();
            turn += ui.dt() * 0.12
            for i in 0..7 {
                let r = 28.0 + i as float * 18.0;
                let k = ui.lerp(0xff6366f1, 0xffec4899, i * 16);
                c.ring(w / 2.0, 160.0, r, ui.opacity(k, 16), width: 10.0)
                c.ring(w / 2.0, 160.0, r, k, width: 10.0, from: turn * (i + 1) as float, turn: 0.18 + 0.09 * i as float)
            }
            if c.hovered() { c.circle(c.pointer_x(), c.pointer_y(), 7.0, ui.opacity(ui.theme.text, 40)) }
        })
    })
}

def pages() { for i in 0..len(PAGES) { if ui.item(PAGES[i], icon: ICONS[i], active: i == page).clicked() { page = i } } }

ui.window("Gallery", 1080, 760, pad: 0);
while ui.frame() {
    // a phone, or a narrow window, gets a menu instead of the sidebar
    let narrow = ui.width() < 640;
    ui.dark(night)
    ui.row(() => {
        if !narrow {
            ui.sidebar(() => {
                ui.row(() => { ui.icon("sparkles", 18).color(ui.theme.accent); ui.text("Gallery").bold() }).pad(9, 8)
                pages()
                ui.spacer()
                ui.row(() => { night = ui.toggle("Dark", night) }).pad(9, 6)
                ui.caption(ui.backend()).pad(9, 0)
            })
        }
        ui.scroll(() => {
            ui.row(() => {
                if narrow { ui.icon_button("menu").menu(() => { pages() }) }
                ui.title(PAGES[page])
                ui.spacer()
                if narrow { night = ui.toggle("", night) }
            })
            if page == 0 { buttons() }
            else if page == 1 { inputs() }
            else if page == 2 { words() }
            else if page == 3 { layout() }
            else if page == 4 { overlays() }
            else if page == 5 { charts() }
            else if page == 6 { lists() }
            else { drawing() }
        }, key: page).pad(narrow ? 16 : 28, 24).gap(14)
    }).grow().gap(0).items(ui.STRETCH)
}
