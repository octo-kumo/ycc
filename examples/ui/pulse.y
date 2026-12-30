// A dashboard with live numbers: records that draw themselves, charts, a sortable
// table, a command palette (Ctrl+K) and both themes.
import std.ui;

type Metric = { name: str, icon: str, unit: str, now: float, trend: [float], color: long };

def (m: Metric) value() -> str { m.unit == "$" ? f"${m.now:.0f}" : f"{m.now:.1f}{m.unit}" }

def (m: Metric) change() -> float {
    let first = m.trend[0];
    first == 0.0 ? 0.0 : (m.now - first) * 100.0 / first
}

def (m: Metric) step(noise: float) {
    let next = m.now * (1.0 + noise);
    m.trend.remove(0)
    m.trend += next
    m.now = next
}

def (m: Metric) view() {
    ui.card(() => {
        ui.row(() => {
            ui.icon(m.icon, 16).color(m.color)
            ui.label(m.name).muted()
            ui.spacer()
            let up = m.change();
            ui.badge(f"{up:+.1f}%", up >= 0.0 ? ui.theme.good : ui.theme.bad)
        })
        ui.text(m.value()).size(26).bold()
        ui.plot(m.trend, high: 46, color: m.color)
    }).gap(6)
}

let metrics: [Metric] = [
    { name: "Revenue", icon: "wallet", unit: "$", now: 48210.0, trend: [41000.0, 42500.0, 41800.0, 44000.0, 45200.0, 44700.0, 46100.0, 47900.0, 47200.0, 48210.0], color: 0xff6366f1 },
    { name: "Visitors", icon: "users", unit: "k", now: 12.8, trend: [13.9, 13.2, 13.5, 12.9, 13.1, 12.4, 12.7, 12.3, 12.6, 12.8], color: 0xff0ea5e9 },
    { name: "Conversion", icon: "target", unit: "%", now: 3.6, trend: [2.9, 3.0, 2.8, 3.1, 3.3, 3.2, 3.4, 3.5, 3.4, 3.6], color: 0xff10b981 },
    { name: "Response", icon: "timer", unit: "ms", now: 142.0, trend: [188.0, 180.0, 184.0, 171.0, 166.0, 169.0, 158.0, 150.0, 147.0, 142.0], color: 0xfff59e0b },
];

type Order = { who: str, what: str, total: long, state: long };
let orders: [Order] = [
    { who: "Ada Lovelace", what: "Analytical Engine, brass", total: 1843, state: 0 },
    { who: "Alan Turing", what: "Paper tape, endless", total: 36, state: 1 },
    { who: "Grace Hopper", what: "Nanosecond of wire (x12)", total: 72, state: 0 },
    { who: "Katherine Johnson", what: "Slide rule, mahogany", total: 119, state: 2 },
    { who: "Edsger Dijkstra", what: "Fountain pen, Montblanc", total: 240, state: 0 },
    { who: "Barbara Liskov", what: "Substitute parts kit", total: 88, state: 1 },
    { who: "Donald Knuth", what: "Reward cheque, framed", total: 256, state: 0 },
];
let STATES = ["Paid", "Pending", "Refunded"];

def (o: Order) view(i: long) {
    ui.row(() => {
        ui.avatar(o.who, 30)
        ui.column(() => {
            ui.text(o.who).medium().truncate()
            ui.caption(o.what).truncate()
        }).gap(0).grow()
        ui.badge(STATES[o.state], o.state == 0 ? ui.theme.good : o.state == 1 ? ui.theme.warn : ui.theme.bad)
        ui.text(f"${o.total}").medium().w(52).items(ui.END)
    }, key: i).pad(10, 8).round(10).hover().gap(12)
}

let PAGES = ["Overview", "Orders", "Customers", "Reports"];
let ICONS = ["layout-dashboard", "shopping-bag", "users", "chart-pie"];
let page = 0;
let night = true;
let live = true;
let span = 1;
let palette = false;
let query = "";
let seed = 7;
let week = [32.0, 41.0, 38.0, 52.0, 61.0, 44.0, 29.0];

def noise() -> float {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    ((seed >> 8) % 1000) as float / 1000.0 - 0.47
}

def nav() {
    ui.sidebar(() => {
        ui.row(() => {
            ui.icon("activity", 18).color(0xffffffff).pad(6).round(9).gradient(0xff818cf8, 0xff6366f1)
            ui.text("Pulse").size(16).bold()
        }).pad_each(4, 2, 0, 12).gap(10)
        for i in 0..len(PAGES) {
            if ui.item(PAGES[i], icon: ICONS[i], active: i == page, hint: i == 1 ? f"{len(orders)}" : "").clicked() { page = i }
        }
        ui.spacer()
        ui.column(() => {
            night = ui.toggle("Dark", night)
            live = ui.toggle("Live", live)
        }).pad(9, 4).gap(10)
        ui.separator()
        ui.row(() => {
            ui.avatar("Grace Hopper", 30)
            ui.column(() => { ui.label("Grace Hopper"); ui.caption("Admiral") }).gap(0)
        }).pad_each(6, 8, 0, 0).gap(10)
    })
}

def goal() {
    ui.row(() => {
        ui.canvas(64, c => {
            let part = metrics[0].now / 60000.0;
            c.ring(32.0, 32.0, 29.0, ui.opacity(ui.theme.accent, 18), width: 7.0)
            c.ring(32.0, 32.0, 29.0, ui.theme.accent, width: 7.0, turn: part)
            c.text(f"{part * 100.0:.0f}%", 32.0, 37.0, ui.theme.text, size: 14, align: ui.CENTER)
        }, wide: 64)
        ui.column(() => { ui.label("Monthly goal"); ui.caption("$60,000 by the end of the month") }).gap(2).grow()
    }).gap(14)
}

def overview() {
    ui.row(() => {
        ui.column(() => { ui.title("Good evening, Grace"); ui.text("Here is how the shop is doing.").muted() }).gap(2)
        ui.spacer()
        span = ui.tabs(span, ["Day", "Week", "Month"])
        if ui.button("Search", icon: "search").tip("Ctrl+K").clicked() { palette = true }
    })
    ui.tiles(210, () => { for m in metrics { m.view() } })
    ui.row(() => {
        ui.card(() => {
            ui.row(() => { ui.heading("Latest orders"); ui.spacer(); if ui.link("See all").clicked() { page = 1 } })
            ui.column(() => { for i in 0..5 { orders[i].view(i) } }).gap(0)
        }).grow(3)
        ui.card(() => {
            ui.heading("Sales by day")
            ui.bars(week, ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], high: 176)
            ui.separator()
            goal()
        }).grow(2)
    }).items(ui.STRETCH).gap(12)
}

def go(name: str, icon: str, to: long) {
    if query != "" && !name.lower().contains(query.lower()) { return; }
    if ui.item(name, icon: icon).clicked() {
        if to < 4 { page = to } else if to == 4 { night = !night } else { live = !live }
        ui.close()
    }
}

ui.window("Pulse", 1180, 780, pad: 0);
ui.accent(0xff6366f1);
while ui.frame() {
    ui.dark(night)
    ui.row(() => {
        nav()
        ui.scroll(() => {
            if page == 0 { overview() }
            else if page == 1 {
                ui.title("Orders")
                ui.card(() => { for i in 0..len(orders) { orders[i].view(i) } }).gap(0)
            } else {
                ui.column(() => {
                    ui.icon(ICONS[page], 40).faint()
                    ui.heading(PAGES[page])
                    ui.text("There is nothing here yet.").muted()
                }).center().grow()
            }
        }).pad(28, 24).gap(18)
    }).grow().gap(0).items(ui.STRETCH)

    if ui.key("ctrl+k") { palette = !palette; query = "" }
    palette = ui.dialog("", palette, () => {
        query = ui.input(query, hint: "Go to ...", icon: "search")
        ui.last().autofocus()
        ui.column(() => {
            go("Overview", "layout-dashboard", 0)
            go("Orders", "shopping-bag", 1)
            go("Customers", "users", 2)
            go("Reports", "chart-pie", 3)
            go("Switch theme", "moon", 4)
            go("Pause live data", "pause", 5)
        }).gap(1)
    }, width: 460)
    if live && ui.every(1500) { for m in metrics { m.step(noise() * 0.05) } }
}
