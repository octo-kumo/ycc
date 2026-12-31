// config_ui.y -- compact inline editor for `ycc config`.
// Normal screen only; config.y I/O runs with the terminal cleared and restored.

import cfg from "./config.y";
import fs;
import path;
import env;
import tui;

export { config_main };

let CU_ESC = "\x1b["; let CU_IND = "  "; let CU_RST = "\x1b[0m";
let CU_BOLD = "\x1b[1m"; let CU_DIM = "\x1b[2m"; let CU_REV = "\x1b[1;7m";
let CU_RED = "\x1b[31m"; let CU_GREEN = "\x1b[32m"; let CU_YELLOW = "\x1b[33m";
let CU_CYAN = "\x1b[36m"; let CU_ENTER = 13; let CU_LF = 10; let CU_BS = 127;
let CU_CTRL_C = 3; let CU_CTRL_S = 19; let CU_SPACE = 32;

type CuEntry = { kind: str, action: str, opt: ConfigOption, initial: str,
    section: str, personal: bool, label: str, ord: long };
type CuRow = { kind: str, action: str, entry: long, section: str, personal: bool,
    label: str, summary: str };
type CuInput = { text: str, pos: long, used: bool };
type CuUi = {
    mode: str, dir: str, parent: str, project_dir: str, has_project: bool,
    entries: [CuEntry], next_ord: long, screen: str, section: str,
    cat_personal: bool, cursor: long, modal: [str], modal_pos: long,
    query: str, qpos: long, input: str, ipos: long, edit_entry: long,
    edit_old: str, pending_kind: str, pending_name: str,
    prev_screen: str, prev_section: str, prev_cursor: long, root_cursor: long,
    search_screen: str, search_section: str, search_cursor: long,
    status: str, status_bad: bool, color: bool, drawn: long, rows: long,
    cols: long, final_msg: str, running: bool, exit_code: long
};

// ---- text ----------------------------------------------------------------

def cu_clean(s: str) -> str {
    let out = "";
    for i in 0..len(s) { let b = byte_at(s, i); out += if b < 32 || b == 127 { "?" } else { chr(b) }; };
    out
}
def cu_paint(on: bool, code: str, s: str) -> str { if !on || s == "" { s } else { code + s + CU_RST } }
def cu_pad(s: str, w: long) -> str {
    if w <= 0 { return ""; };
    let c = tui.clip_right(s, w); let n = w - tui.cell_width(c);
    if n > 0 { c + " ".repeat(n) } else { c }
}
def cu_prev(s: str, p: long) -> long {
    let i = p; if i > len(s) { i = len(s); };
    if i > 0 { i = i - 1; while (i > 0 && (byte_at(s, i) & 192) == 128) { i = i - 1; }; };
    i
}
def cu_next(s: str, p: long) -> long {
    let i = p; let n = len(s);
    if i < n { i = i + 1; while (i < n && (byte_at(s, i) & 192) == 128) { i = i + 1; }; };
    if i > n { i = n; }; i
}
def cu_edit_key(s: str, p: long, k: long) -> CuInput {
    if k == tui.KEY_LEFT { return { text: s, pos: cu_prev(s, p), used: true }; };
    if k == tui.KEY_RIGHT { return { text: s, pos: cu_next(s, p), used: true }; };
    if k == tui.KEY_HOME { return { text: s, pos: 0, used: true }; };
    if k == tui.KEY_END { return { text: s, pos: len(s), used: true }; };
    if k == tui.KEY_DELETE { let n = cu_next(s, p); return { text: if n > p { s[:p] + s[n:] } else { s }, pos: p, used: true }; };
    if k == CU_BS || k == 8 { let q = cu_prev(s, p); return { text: if q < p { s[:q] + s[p:] } else { s }, pos: q, used: true }; };
    if k == 21 { return { text: "", pos: 0, used: true }; };
    if k >= 32 && k < 4096 && k != 127 { return { text: s[:p] + chr(k) + s[p:], pos: p + 1, used: true }; };
    { text: s, pos: p, used: false }
}
def cu_edit_view(s: str, p: long, w: long) -> str {
    if w <= 1 { return ""; };
    let l = cu_clean(s[:p]); let r = cu_clean(s[p:]); let lw = tui.cell_width(l); let rw = tui.cell_width(r);
    let caret = cu_paint(true, CU_CYAN, "▏");
    if lw + rw + 1 <= w { return l + caret + r; };
    if rw == 0 { return tui.clip_left(l, w - 1) + caret; };
    if lw > w - 4 { l = tui.clip_left(l, w - 4); lw = tui.cell_width(l); };
    let rem = w - 1 - lw; if rem < 1 { rem = 1; };
    l + caret + tui.clip_right(r, rem)
}

// ---- model ---------------------------------------------------------------

def cu_sec_names() -> [str] {
    ["General", "Targets", "Build", "Dependencies", "Web", "Advanced", "Diagnostics", "Output", "Editor"]
}
def cu_sec_rank(s: str) -> long {
    let a = cu_sec_names();
    for i in 0..len(a) { if a[i] == s { return i; }; }; 99
}
def cu_action_label(a: str) -> str {
    if a == "add-bin" { "+ Add executable" } else if a == "add-dep" { "+ Add dependency" } else if a == "add-define" { "+ Add define" } else { "+ Add" }
}
def cu_action_sec(a: str) -> str {
    if a == "add-bin" { "Targets" } else if a == "add-dep" { "Dependencies" } else { "Advanced" }
}
def cu_action_help(a: str) -> str {
    if a == "add-bin" { "Add an executable and its source file." } else if a == "add-dep" { "Add a dependency NAME, then { path = \"../lib\" }." } else { "Add a [defines] build input." }
}
def cu_pretty(o: ConfigOption, v: str) -> str {
    if "true" in o.choices && "false" in o.choices { return if v == "true" { "On" } else if v == "false" { "Off" } else { v }; };
    v
}
def cu_widget(o: ConfigOption, v: str) -> str {
    if o.multi { "‹ " + cu_clean(v.replace(",", ", ")) + " ›" }
    else if len(o.choices) > 0 { "‹ " + cu_clean(cu_pretty(o, v)) + " ›" }
    else if v == "" { "(empty)" } else { cu_clean(v) }
}
def cu_opt_entry(o: ConfigOption, ord: long) -> CuEntry {
    { kind: "option", action: "", opt: o, initial: o.value, section: o.section, personal: o.personal, label: o.label, ord: ord }
}
def cu_act_entry(a: str, ord: long) -> CuEntry {
    let sec = cu_action_sec(a); let label = cu_action_label(a);
    let o: ConfigOption = { key: "", section: sec, label: label, choices: [], value: "", default_value: "", help: cu_action_help(a), personal: false, multi: false };
    { kind: "action", action: a, opt: o, initial: "", section: sec, personal: false, label: label, ord: ord }
}
def cu_cmp(a: CuEntry, b: CuEntry) -> long {
    if a.personal != b.personal { return if a.personal { 1 } else { -1 }; };
    let x = cu_sec_rank(a.section); let y = cu_sec_rank(b.section);
    if x != y { return if x < y { -1 } else { 1 }; };
    if a.kind != b.kind { return if a.kind == "option" { -1 } else { 1 }; };
    if a.ord != b.ord { return if a.ord < b.ord { -1 } else { 1 }; };
    0
}
def cu_allowed(u: CuUi, e: CuEntry) -> bool {
    if u.mode == "user" { e.personal } else if u.mode == "project" { !e.personal } else { true }
}
def cu_load(u: CuUi, dir: str) -> void {
    let opts = if dir == "" { options("") } else { options(dir) };
    u.entries = []; u.next_ord = 0;
    for o in opts {
        if u.mode == "user" && !o.personal { continue; };
        if u.mode == "project" && o.personal { continue; };
        u.entries += cu_opt_entry(o, u.next_ord); u.next_ord = u.next_ord + 1;
    };
    if u.has_project && u.mode != "user" {
        for a in ["add-bin", "add-dep", "add-define"] {
            u.entries += cu_act_entry(a, u.next_ord); u.next_ord = u.next_ord + 1;
        };
    };
    u.entries.sort(cu_cmp)
}
def cu_val(u: CuUi, key: str) -> str {
    for e in u.entries { if e.kind == "option" && e.opt.key == key { return e.opt.value; }; }; ""
}
def cu_count(u: CuUi, p: str) -> long {
    let n = 0; for e in u.entries { if e.kind == "option" && e.opt.key.starts_with(p) { n = n + 1; }; }; n
}
def cu_changes(u: CuUi) -> [CuEntry] {
    let out: [CuEntry] = [];
    for e in u.entries { if e.kind == "option" && e.opt.value != e.initial { out += e; }; };
    out
}
def cu_dirty(u: CuUi, sec: str, personal: bool) -> bool {
    for e in u.entries {
        if e.kind == "option" && e.section == sec && e.personal == personal && e.opt.value != e.initial { return true; };
    }; false
}
def cu_name(u: CuUi) -> str {
    let n = cu_val(u, "package.name");
    if n != "" { n } else if u.project_dir != "" { path.basename(u.project_dir) } else { "ycc config" }
}
def cu_short_path(p: str) -> str {
    let h = env.get("HOME") ?? "";
    if h != "" && (p == h || p.starts_with(h + "/")) { "~" + p[len(h):] } else { p }
}
def cu_summary(u: CuUi, sec: str) -> str {
    if sec == "General" { let s = cu_val(u, "package.src"); return if s == "" { cu_name(u) } else { cu_name(u) + " · src " + s }; };
    if sec == "Targets" {
        let p: [str] = []; if cu_val(u, "package.lib") != "" { p += "library"; };
        let n = cu_count(u, "bin."); if n == 1 { p += "1 executable"; } else if n > 1 { p += n as str + " executables"; };
        return if len(p) == 0 { "no targets" } else { join(p, " · ") };
    };
    if sec == "Build" {
        let p: [str] = [];
        for k in ["build.target", "build.arch", "build.optimize"] { let v = cu_val(u, k); if v != "" { p += v.replace(",", ", "); }; };
        let g = cu_val(u, "package.gc"); if g != "" { p += "gc " + g; };
        return if len(p) == 0 { "defaults" } else { join(p, " · ") };
    };
    if sec == "Dependencies" {
        let n = cu_count(u, "dependencies.");
        return if n == 0 { "none" } else if n == 1 { "1 package" } else { n as str + " packages" };
    };
    if sec == "Diagnostics" {
        let f = cu_val(u, "diagnostics.format"); let c = cu_val(u, "diagnostics.color");
        let s = if f == "" { "compact" } else { f }; return if c == "" { s } else { s + " · " + c + " color" };
    };
    if sec == "Output" { let s = cu_val(u, "output.stats"); return if s == "" { "summary" } else { s }; };
    if sec == "Editor" {
        let e = cu_val(u, "diagnostics.editor"); let l = cu_val(u, "diagnostics.links");
        let s = if e == "" { "auto" } else { e }; return if l == "" { s } else { s + " · links " + l };
    };
    let n = 0;
    for e in u.entries { if e.kind == "option" && e.section == sec && e.opt.value != e.opt.default_value { n = n + 1; }; };
    if n == 0 { "defaults" } else if n == 1 { "1 overridden" } else { n as str + " overridden" }
}
def cu_root_rows(u: CuUi) -> [CuRow] {
    let out: [CuRow] = [];
    if !u.has_project && u.mode != "user" {
        out += { kind: "action", action: "create-project", entry: -1, section: "", personal: false, label: "Create a project here", summary: "write a minimal y.toml and src/main.y" };
    };
    for pers in [false, true] {
        if (pers && u.mode == "project") || (!pers && u.mode == "user") { continue; };
        for sec in cu_sec_names() {
            let found = false;
            for e in u.entries { if cu_allowed(u, e) && e.personal == pers && e.section == sec { found = true; break; }; };
            if found {
                let s = cu_summary(u, sec); if cu_dirty(u, sec, pers) { s += " ●"; };
                out += { kind: "category", action: "", entry: -1, section: sec, personal: pers, label: sec, summary: s };
            };
        };
    };
    out
}
def cu_section_rows(u: CuUi) -> [CuRow] {
    let out: [CuRow] = [];
    for i in 0..len(u.entries) {
        let e = u.entries[i];
        if !cu_allowed(u, e) || e.section != u.section || e.personal != u.cat_personal { continue; };
        let s = if e.kind == "option" { cu_widget(e.opt, e.opt.value) } else { "" };
        out += { kind: e.kind, action: e.action, entry: i, section: e.section, personal: e.personal, label: e.label, summary: s };
    };
    out
}
def cu_search_rows(u: CuUi) -> [CuRow] {
    let out: [CuRow] = []; let q = u.query.trim().lower();
    for i in 0..len(u.entries) {
        let e = u.entries[i]; if !cu_allowed(u, e) || e.kind != "option" { continue; };
        let hay = (e.opt.key + " " + e.label + " " + e.section + " " + e.opt.help).lower();
        let ok = true; for term in q.split(" ") { if term != "" && !hay.contains(term) { ok = false; }; };
        if !ok { continue; };
        out += { kind: "option", action: "", entry: i, section: e.section, personal: e.personal, label: e.section + " › " + e.label, summary: cu_widget(e.opt, e.opt.value) };
    };
    out
}
def cu_base(u: CuUi) -> str {
    if u.screen == "choose" || u.screen == "edit" || u.screen == "add" { u.prev_screen } else { u.screen }
}
def cu_rows(u: CuUi, s: str) -> [CuRow] {
    if s == "root" { cu_root_rows(u) } else if s == "section" { cu_section_rows(u) } else if s == "search" { cu_search_rows(u) } else { [] }
}
def cu_move(u: CuUi, d: long, n: long) -> void {
    if n <= 0 { u.cursor = 0; return; };
    let c = u.cursor + d; if c < 0 { c = 0; }; if c >= n { c = n - 1; }; u.cursor = c
}
def cu_restore(u: CuUi) -> void { u.screen = u.prev_screen; u.section = u.prev_section; u.cursor = u.prev_cursor }
def cu_note(u: CuUi, msg: str, bad: bool) -> void { u.status = msg; u.status_bad = bad }

// ---- rendering -----------------------------------------------------------

def cu_colors(u: CuUi) -> bool {
    if (env.get("NO_COLOR") ?? "") != "" { return false; };
    let c = cu_val(u, "diagnostics.color");
    if c == "never" { false } else if c == "always" { true } else { tui.is_tty(1) }
}
def cu_two(u: CuUi, left: str, lc: str, right: str, rc: str, w: long) -> str {
    let l = cu_clean(left); let r = cu_clean(right); let rw = tui.cell_width(r);
    if rw > w { return cu_paint(u.color, rc, tui.clip_right(r, w)); };
    if r != "" && rw + 6 > w { return cu_paint(u.color, rc, r); };
    let maxl = w - rw - (if r == "" { 0 } else { 1 });
    if tui.cell_width(l) > maxl { l = tui.clip_right(l, maxl); };
    let ls = cu_paint(u.color, lc, l);
    if r == "" { return ls; };
    let gap = w - tui.cell_width(l) - rw; if gap < 1 { gap = 1; };
    ls + " ".repeat(gap) + cu_paint(u.color, rc, r)
}
def cu_head(u: CuUi, w: long) -> str {
    let base = cu_base(u); let n = len(cu_changes(u));
    let tail = if n > 0 { " · " + n as str + " modified" } else { "" };
    if base == "search" {
        let l = if u.query == "" { "Search settings" } else { "/ " + u.query };
        return CU_IND + cu_two(u, l, CU_BOLD, "esc back", CU_DIM, w);
    };
    if base == "section" {
        let pers = u.cat_personal || u.mode == "user" || !u.has_project;
        let f = if pers { "config.toml" } else { "y.toml" };
        return CU_IND + cu_two(u, cu_name(u) + " / " + u.section, CU_BOLD, f + tail, CU_DIM, w);
    };
    let l = if u.has_project { cu_name(u) } else if u.mode == "user" { "Personal preferences" } else { "ycc config" };
    let r = if u.has_project { "y.toml" } else if u.mode == "user" { "config.toml" } else { "no project" };
    CU_IND + cu_two(u, l, CU_BOLD, r + tail, CU_DIM, w)
}
def cu_row_line(u: CuUi, r: CuRow, on: bool, lw: long, w: long) -> str {
    let lbl = cu_clean(r.label);
    if r.kind == "action" {
        if on { return CU_IND + cu_paint(u.color, CU_REV, cu_pad("› " + lbl, w)); };
        return CU_IND + "  " + cu_paint(u.color, CU_GREEN, lbl);
    };
    let dirty = false;
    if r.kind == "option" {
        let e = u.entries[r.entry];
        dirty = e.kind == "option" && e.opt.value != e.initial;
    };
    let plain = "› " + cu_pad(lbl, lw) + "  " + cu_clean(r.summary) + (if dirty { " ●" } else { "" });
    if on { return CU_IND + cu_paint(u.color, CU_REV, cu_pad(plain, w)); };
    let val = tui.clip_right(cu_clean(r.summary), w - 2 - lw - 2);
    CU_IND + "  " + cu_paint(u.color, CU_BOLD, cu_pad(lbl, lw)) + "  " + val + (if dirty { cu_paint(u.color, CU_YELLOW, " ●") } else { "" })
}
def cu_list(u: CuUi, base: str, rows: [CuRow], sel: long, w: long) -> { lines: [str], sel: long } {
    let lines: [str] = []; let sl = -1; let lw = 8;
    let cap = if base == "search" { 30 } else if base == "root" { 16 } else { 24 };
    if w < 34 { cap = w / 2; }; if cap < 8 { cap = 8; };
    for r in rows { let x = tui.cell_width(cu_clean(r.label)); if x > lw { lw = x; }; };
    if lw > cap { lw = cap; };
    if base == "root" {
        let last = -1;
        for i in 0..len(rows) {
            let r = rows[i]; let p = if r.personal { 1 } else { 0 };
            if p != last {
                last = p;
                if p == 1 {
                    lines += CU_IND + cu_two(u, "PERSONAL", CU_CYAN + CU_BOLD, "applies everywhere", CU_DIM, w);
                } else {
                    lines += CU_IND + cu_two(u, "PROJECT", CU_CYAN + CU_BOLD, if u.has_project { "y.toml" } else { "no y.toml" }, CU_DIM, w);
                };
            };
            if i == sel { sl = len(lines); };
            lines += cu_row_line(u, r, i == sel, lw, w);
        };
    } else {
        for i in 0..len(rows) { if i == sel { sl = len(lines); }; lines += cu_row_line(u, rows[i], i == sel, lw, w); };
    };
    if len(rows) == 0 {
        let msg = if base == "search" { "No settings match this search." } else if base == "root" { "No settings available." } else { "No settings in this section." };
        lines += CU_IND + cu_paint(u.color, CU_DIM, msg);
    };
    { lines: lines, sel: sl }
}
def cu_help_line(u: CuUi, e: CuEntry, w: long) -> str {
    let t = if e.kind == "action" { cu_action_help(e.action) } else { e.opt.help };
    if t == "" { t = e.opt.label; };
    CU_IND + cu_paint(u.color, CU_DIM, tui.clip_right(cu_clean(t), w))
}
def cu_modal_lines(u: CuUi, title: str, w: long, cap: long) -> [str] {
    let lines: [str] = [];
    if title != "" { lines += CU_IND + cu_paint(u.color, CU_BOLD, tui.clip_right(title, w)); };
    let room = cap - len(lines); let n = len(u.modal);
    if room <= 0 || n == 0 { return lines; };
    let start = 0;
    if n > room {
        start = u.modal_pos - room / 2; if start < 0 { start = 0; }; if start > n - room { start = n - room; };
    };
    let stop = start + room; if stop > n { stop = n; };
    let multi = u.screen == "choose" && u.edit_entry >= 0 && u.edit_entry < len(u.entries) && u.entries[u.edit_entry].opt.multi;
    let selected: [str] = [];
    if multi { selected = split(u.entries[u.edit_entry].opt.value, ","); };
    for i in start..stop {
        let chosen = multi && (u.modal[i] in selected);
        let mark = if !multi { "" } else if chosen { "[x] " } else { "[ ] " };
        let t = mark + cu_clean(u.modal[i]);
        if i == u.modal_pos { lines += CU_IND + cu_paint(u.color, CU_REV, cu_pad("› " + t, w - 2)); }
        else if chosen { lines += CU_IND + "  " + cu_paint(u.color, CU_GREEN, t); }
        else { lines += CU_IND + "  " + t; };
    };
    lines
}
def cu_input_line(u: CuUi, w: long) -> str {
    if u.screen == "search" { return CU_IND + cu_paint(u.color, CU_CYAN + CU_BOLD, "/ ") + cu_edit_view(u.query, u.qpos, w - 2); };
    if u.screen == "edit" {
        let label = cu_clean(u.entries[u.edit_entry].label) + ": ";
        return CU_IND + cu_paint(u.color, CU_CYAN + CU_BOLD, label) + cu_edit_view(u.input, u.ipos, w - tui.cell_width(label));
    };
    let label = if u.pending_name == "" {
        if u.pending_kind == "bin" { "Executable name: " } else if u.pending_kind == "dependencies" { "Dependency name: " } else { "Define name: " }
    } else { u.pending_kind + "." + u.pending_name + " = " };
    CU_IND + cu_paint(u.color, CU_CYAN + CU_BOLD, label) + cu_edit_view(u.input, u.ipos, w - tui.cell_width(label))
}
def cu_foot(u: CuUi, w: long) -> str {
    let base = cu_base(u);
    let multi = u.screen == "choose" && u.edit_entry >= 0 && u.edit_entry < len(u.entries) && u.entries[u.edit_entry].opt.multi;
    let full = if u.screen == "parent" { "↑↓ select · enter confirm · esc cancel" }
        else if u.screen == "save" { "↑↓ select · enter confirm · esc back" }
        else if u.screen == "choose" { if multi { "↑↓ move · space toggle · enter apply · esc cancel" } else { "↑↓ choose · enter apply · esc cancel" } }
        else if u.screen == "edit" { "enter apply · esc cancel" }
        else if u.screen == "add" { "enter continue · esc cancel" }
        else if base == "search" { "type to filter · ↑↓ move · enter edit · esc back" }
        else if base == "section" { "↑↓ move · ←→ change · enter edit · r reset · / search · s save · esc back" }
        else { "↑↓ move · enter open · / search · s save · esc exit" };
    let short = if u.screen == "edit" { "enter apply · esc cancel" }
        else if u.screen == "choose" { if multi { "↑↓ · space · enter · esc" } else { "↑↓ · enter · esc" } }
        else if u.screen == "parent" || u.screen == "save" { "↑↓ · enter · esc" }
        else if base == "section" { "↑↓ · ←→ · enter · r · / · s · esc" }
        else if base == "search" { "type · ↑↓ · enter · esc" }
        else { "↑↓ · enter · / · s · esc" };
    CU_IND + cu_paint(u.color, CU_DIM, tui.clip_right(if tui.cell_width(full) + 2 <= w { full } else { short }, w))
}
def cu_parent_lines(u: CuUi, w: long) -> [str] {
    let out: [str] = [];
    out += CU_IND + cu_two(u, "ycc config", CU_BOLD, "project detected", CU_DIM, w);
    out += CU_IND + cu_paint(u.color, CU_BOLD, tui.clip_right("Found a project in a parent directory", w));
    out += CU_IND + cu_paint(u.color, CU_CYAN, tui.clip_right(cu_short_path(u.parent) + "/y.toml", w));
    out += "";
    for l in cu_modal_lines(u, "", w, 3) { out += l; };
    out += CU_IND + cu_paint(u.color, CU_DIM, tui.clip_right("↑↓ select · enter confirm · esc cancel", w));
    out
}
def cu_save_lines(u: CuUi, w: long) -> [str] {
    let out: [str] = []; let cs = cu_changes(u);
    out += CU_IND + cu_two(u, cu_name(u), CU_BOLD, len(cs) as str + " unsaved changes", CU_DIM, w);
    let room = u.rows - 9; if room < 0 { room = 0; }; let n = 0;
    for e in cs {
        if n >= room { break; };
        out += CU_IND + tui.clip_right(e.section + " › " + e.label + "  " + cu_widget(e.opt, e.initial) + " → " + cu_widget(e.opt, e.opt.value), w);
        n = n + 1;
    };
    if len(cs) > n { out += CU_IND + cu_paint(u.color, CU_DIM, "+ " + (len(cs) - n) as str + " more changes"); };
    out += "";
    for l in cu_modal_lines(u, "", w, 3) { out += l; };
    out += CU_IND + cu_paint(u.color, CU_DIM, tui.clip_right("↑↓ select · enter confirm · esc back", w));
    out
}
def cu_draw(u: CuUi, lines: [str]) -> void {
    let maxh = u.rows - 1; if maxh < 1 { maxh = 1; };
    let out: [str] = [];
    for l in lines { if len(out) >= maxh { break; }; out += tui.clip_right(l, u.cols); };
    let n = len(out); let total = if n > u.drawn { n } else { u.drawn };
    let buf = "\r"; if u.drawn > 0 { buf += CU_ESC + u.drawn as str + "A"; };
    for i in 0..total { buf += CU_ESC + "2K"; if i < n { buf += out[i]; }; buf += "\r\n"; };
    if total > n { buf += CU_ESC + (total - n) as str + "A"; };
    print(buf); u.drawn = n
}
def cu_erase(u: CuUi) -> void {
    if u.drawn <= 0 { return; };
    let n = u.drawn; let buf = "\r" + CU_ESC + n as str + "A";
    for i in 0..n { buf += CU_ESC + "2K"; if i < n - 1 { buf += "\r\n"; }; };
    if n > 1 { buf += "\r" + CU_ESC + (n - 1) as str + "A"; };
    print(buf); u.drawn = 0
}
def cu_preview(u: CuUi) -> [str] {
    let lines: [str] = [];
    if u.section == "Diagnostics" {
        let mode = cu_val(u, "diagnostics.format");
        lines += CU_IND + cu_paint(u.color, CU_RED, "error") + " src/main.y:2:9";
        if mode != "compact" { lines += CU_IND + "1 │ let name = \"Y\";"; }
        lines += CU_IND + "2 │ println(nme);";
        lines += CU_IND + "  │         " + cu_paint(u.color, CU_RED, "^^^") + " unknown name 'nme'";
        if mode == "rich" { lines += CU_IND + "  = help: check the spelling"; }
    } else if u.section == "Output" {
        let progress = cu_val(u, "output.test_progress");
        if progress == "simple" { lines += CU_IND + "⠹ 2/5" }
        if progress == "rolling" {
            lines += CU_IND + cu_paint(u.color, CU_CYAN + CU_BOLD, "RUN") + "   test/math.y › add";
            lines += CU_IND + "2/5 · 2 passed · 0 failed"
        }
        let stats = cu_val(u, "output.stats");
        if stats != "none" {
            lines += CU_IND + cu_paint(u.color, CU_GREEN, "Built") + " hello → build/hello · 365 B · 1ms";
            if stats == "summary" { lines += CU_IND + "main.y 16% · other 84%" }
            else { lines += CU_IND + "src/main.y    58 B    16%"; }
            if stats == "full" { lines += CU_IND + "runtime      307 B    84%"; }
        }
    }
    lines
}

def cu_render(u: CuUi) -> void {
    u.color = cu_colors(u);
    let sz = tui.size(); u.rows = sz.rows; u.cols = sz.cols;
    let w = u.cols - 2; if w < 4 { w = 4; };
    if u.screen == "parent" { cu_draw(u, cu_parent_lines(u, w)); return; };
    if u.screen == "save" { cu_draw(u, cu_save_lines(u, w)); return; };
    let base = cu_base(u); let rows = cu_rows(u, base);
    let sel = if u.screen == "root" || u.screen == "section" || u.screen == "search" { u.cursor } else { u.prev_cursor };
    if len(rows) == 0 { sel = -1; } else {
        if sel < 0 { sel = 0; }; if sel >= len(rows) { sel = len(rows) - 1; };
    };
    let lv = cu_list(u, base, rows, sel, w);
    let lines: [str] = [cu_head(u, w)];
    let status_on = u.status != ""; let input_on = u.screen == "search" || u.screen == "edit" || u.screen == "add";
    let max_lines = u.rows - 1; if max_lines < 1 { max_lines = 1; };
    let fixed = 2 + (if status_on { 1 } else { 0 }) + (if input_on { 1 } else { 0 });
    let avail = max_lines - fixed; if avail < 0 { avail = 0; };
    let bottom: [str] = [];
    if u.screen == "choose" {
        let cap = avail - 3; if cap < 1 { cap = 1; };
        let eo = u.entries[u.edit_entry].opt;
        let title = cu_clean(eo.label);
        if eo.multi { title += " · " + len(split(eo.value, ",")) as str + " selected"; };
        let menu = cu_modal_lines(u, title, w, cap);
        let extra = avail - len(menu) - 3; if extra > 1 { extra = 1; };
        if extra > 0 { bottom += cu_help_line(u, u.entries[u.edit_entry], w); };
        bottom += menu;
    } else if base == "section" || u.screen == "edit" {
        let cap = avail - 3; if cap > 2 { cap = 2; };
        if cap > 0 {
            if u.screen == "edit" { bottom += cu_help_line(u, u.entries[u.edit_entry], w); }
            else if u.screen != "add" && sel >= 0 && sel < len(rows) {
                let r = rows[sel];
                if r.kind == "action" { bottom += CU_IND + cu_paint(u.color, CU_DIM, tui.clip_right(cu_action_help(r.action), w)); }
                else { bottom += cu_help_line(u, u.entries[r.entry], w); };
            };
        };
    };
    if u.screen == "section" {
        let sample = cu_preview(u);
        if len(sample) + len(bottom) + len(lv.lines) <= avail { bottom += sample }
    }
    let list_min = if len(lv.lines) < 3 { len(lv.lines) } else { 3 };
    while len(bottom) > 0 && avail - len(bottom) < list_min { bottom = bottom[:len(bottom) - 1]; };
    let budget = avail - len(bottom); if budget < 1 { budget = 1; };
    if len(lv.lines) <= budget { for l in lv.lines { lines += l; }; }
    else {
        let start = 0;
        if lv.sel >= 0 {
            start = lv.sel - budget / 2; if start < 0 { start = 0; };
            if start + budget > len(lv.lines) { start = len(lv.lines) - budget; };
        };
        for i in start..(start + budget) { lines += lv.lines[i]; };
    };
    for l in bottom { lines += l; };
    if status_on { lines += CU_IND + cu_paint(u.color, if u.status_bad { CU_RED } else { CU_GREEN }, tui.clip_right(cu_clean(u.status), w)); };
    if input_on { lines += cu_input_line(u, w); };
    lines += cu_foot(u, w);
    cu_draw(u, lines)
}

// ---- state changes -------------------------------------------------------

def cu_suspend(u: CuUi) -> void { cu_erase(u); tui.show_cursor(); tui.restore() }
def cu_resume(u: CuUi) -> void { if tui.raw_mode() { tui.hide_cursor(); }; u.color = cu_colors(u) }
def cu_init_project(u: CuUi) -> void {
    let pending = cu_changes(u);
    cu_suspend(u); init(u.dir);
    u.project_dir = u.dir; u.has_project = true; cu_load(u, u.dir);
    for change in pending {
        for e in u.entries {
            if e.personal && e.opt.key == change.opt.key { e.opt.value = change.opt.value }
        }
    }
    cu_resume(u); u.screen = "root"; u.section = ""; u.cursor = 0;
    cu_note(u, "Created project · customize settings below", false)
}
def cu_use_parent(u: CuUi) -> void {
    cu_suspend(u); u.project_dir = u.parent; u.has_project = true; cu_load(u, u.parent);
    cu_resume(u); u.screen = "root"; u.section = ""; u.cursor = 0;
    cu_note(u, "Editing " + cu_short_path(u.parent) + "/y.toml", false)
}
def cu_save_now(u: CuUi) -> bool {
    let cs = cu_changes(u);
    if len(cs) == 0 { cu_note(u, "No unsaved changes", false); return false; };
    let opts: [ConfigOption] = []; for e in cs { opts += e.opt; };
    let target = if !u.has_project || u.mode == "user" { "" } else { u.project_dir };
    cu_suspend(u); save(target, opts); cu_resume(u);
    for e in u.entries { if e.kind == "option" { e.initial = e.opt.value; }; };
    true
}
def cu_overlay(u: CuUi, screen: str, entry: long) -> void {
    u.prev_screen = u.screen; u.prev_section = u.section; u.prev_cursor = u.cursor;
    u.edit_entry = entry; u.screen = screen; u.modal_pos = 0; u.status = ""; u.status_bad = false
}
def cu_edit_row(u: CuUi, r: CuRow) -> void {
    let e = u.entries[r.entry]; u.edit_old = e.opt.value;
    if len(e.opt.choices) > 0 {
        cu_overlay(u, "choose", r.entry); u.modal = e.opt.choices; u.modal_pos = 0;
        if e.opt.multi {
            let parts = split(e.opt.value, ",");
            for i in 0..len(e.opt.choices) { if e.opt.choices[i] in parts { u.modal_pos = i; break; }; };
        } else {
            for i in 0..len(e.opt.choices) { if e.opt.choices[i] == e.opt.value { u.modal_pos = i; break; }; };
        };
    } else {
        cu_overlay(u, "edit", r.entry); u.input = e.opt.value; u.ipos = len(u.input);
    };
}
def cu_open_save(u: CuUi) -> void {
    cu_overlay(u, "save", -1); u.modal = ["Save changes", "Discard changes", "Continue editing"]
}
def cu_open_search(u: CuUi) -> void {
    u.search_screen = u.screen; u.search_section = u.section; u.search_cursor = u.cursor;
    u.screen = "search"; u.query = ""; u.qpos = 0; u.cursor = 0; u.status = ""
}
def cu_close_search(u: CuUi) -> void {
    u.screen = u.search_screen; u.section = u.search_section; u.cursor = u.search_cursor;
    u.query = ""; u.qpos = 0; u.status = ""
}
def cu_cycle(u: CuUi, r: CuRow, d: long) -> void {
    if r.entry < 0 || r.entry >= len(u.entries) { return; };
    let e = u.entries[r.entry];
    if e.kind != "option" { return; };
    if e.opt.multi { cu_note(u, "Press Enter, then Space to select several", false); return; };
    let n = len(e.opt.choices);
    if n == 0 { return; };
    let at = -1; for i in 0..n { if e.opt.choices[i] == e.opt.value { at = i; break; }; };
    let nxt = if at < 0 { if d > 0 { 0 } else { n - 1 } } else { (at + d + n) % n };
    e.opt.value = e.opt.choices[nxt]; u.status = ""
}
def cu_reset_row(u: CuUi, r: CuRow) -> void {
    if r.entry < 0 || r.entry >= len(u.entries) { return; };
    let e = u.entries[r.entry]; if e.kind != "option" { return; };
    let name = e.section + " › " + e.label;
    if e.opt.value == e.opt.default_value { cu_note(u, name + " is already at its default", false); return; };
    e.opt.value = e.opt.default_value; cu_note(u, "Reset " + name + " to default", false)
}
def cu_valid_name(kind: str, name: str) -> bool {
    if name == "" { return false; };
    for i in 0..len(name) {
        let b = byte_at(name, i); let c = chr(b);
        let ok = (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || (b >= '0' && b <= '9') || c == "_" || (c == "-" && kind != "defines");
        if !ok { return false; };
    };
    if kind == "defines" { let b0 = byte_at(name, 0); if !((b0 >= 'a' && b0 <= 'z') || (b0 >= 'A' && b0 <= 'Z') || b0 == '_') { return false; }; };
    if kind == "bin" && (name == "obj" || name == "git") { return false; };
    true
}
def cu_exists(u: CuUi, key: str) -> bool {
    for e in u.entries { if e.kind == "option" && e.opt.key == key { return true; }; }; false
}
def cu_add_key(u: CuUi) -> void {
    let v = u.input.trim();
    if u.pending_kind != "defines" && v == "" { cu_note(u, "Value is required", true); return; };
    let key = u.pending_kind + "." + u.pending_name;
    let o = option(key); let initial = o.value; o.value = v;
    let e = cu_opt_entry(o, u.next_ord); e.initial = initial; u.next_ord = u.next_ord + 1;
    u.entries += e; u.entries.sort(cu_cmp);
    let idx = 0; for i in 0..len(u.entries) { if u.entries[i].opt.key == key { idx = i; break; }; };
    u.screen = u.prev_screen; u.section = e.section; u.cat_personal = false; cu_note(u, "Added " + key, false);
    u.cursor = 0; let rows = cu_rows(u, cu_base(u));
    for i in 0..len(rows) { if rows[i].entry == idx { u.cursor = i; break; }; };
}
def cu_add_step(u: CuUi) -> void {
    if u.pending_name != "" { cu_add_key(u); return; };
    let name = u.input.trim();
    if name == "" { cu_note(u, "Name is required", true); return; };
    if !cu_valid_name(u.pending_kind, name) { cu_note(u, "Invalid name for " + u.pending_kind, true); return; };
    if cu_exists(u, u.pending_kind + "." + name) { cu_note(u, name + " already exists", true); return; };
    u.pending_name = name;
    if u.pending_kind == "bin" { u.input = "src/" + name + ".y"; }
    else if u.pending_kind == "dependencies" { u.input = "{ path = \"../" + name + "\" }"; }
    else { u.input = "1"; };
    u.ipos = len(u.input); u.status = ""; u.status_bad = false
}

// ---- keys ----------------------------------------------------------------

def cu_menu_key(u: CuUi, k: long) -> void {
    let n = len(u.modal); if n == 0 { return; };
    let multi = u.screen == "choose" && u.entries[u.edit_entry].opt.multi;
    if multi {
        u.status = "";
        if k == CU_SPACE {
            let opt = u.entries[u.edit_entry].opt;
            let parts = split(opt.value, ",");
            let item = u.modal[u.modal_pos];
            let at = parts.index(item);
            if at < 0 { parts += item }
            else if len(parts) == 1 {
                cu_note(u, "Select at least one " + opt.label.lower(), true);
                return;
            } else { parts.remove(at); }
            opt.value = join(parts, ",");
            return;
        }
    }
    if k == tui.KEY_UP || k == tui.KEY_LEFT { u.modal_pos = (u.modal_pos + n - 1) % n; }
    else if k == tui.KEY_DOWN || k == tui.KEY_RIGHT { u.modal_pos = (u.modal_pos + 1) % n; }
    else if k == tui.KEY_HOME { u.modal_pos = 0; }
    else if k == tui.KEY_END { u.modal_pos = n - 1; }
    else if k == tui.KEY_ESC || k == CU_CTRL_C {
        if u.screen == "parent" { u.running = false; u.exit_code = 0; }
        else if u.screen == "choose" { u.entries[u.edit_entry].opt.value = u.edit_old; cu_restore(u); u.status = ""; }
        else { cu_restore(u); u.status = ""; };
        return;
    } else if k == CU_ENTER || k == CU_LF {
        if u.screen == "parent" {
            if u.modal_pos == 0 { cu_use_parent(u); }
            else if u.modal_pos == 1 { cu_init_project(u); }
            else { u.running = false; u.exit_code = 0; };
        } else if u.screen == "save" {
            if u.modal_pos == 0 {
                let n = len(cu_changes(u));
                if cu_save_now(u) { u.final_msg = "  Saved " + n as str + (if n == 1 { " change" } else { " changes" }); }
                else { u.final_msg = ""; };
                u.running = false; u.exit_code = 0;
            } else if u.modal_pos == 1 { u.final_msg = ""; u.running = false; u.exit_code = 0; }
            else { cu_restore(u); u.status = ""; };
        } else {
            let e = u.entries[u.edit_entry];
            if !multi { e.opt.value = u.modal[u.modal_pos]; }
            let name = e.section + " › " + e.label; cu_restore(u); cu_note(u, "Updated " + name, false);
        };
        return;
    } else { return; };
    if u.screen == "choose" && !multi { u.entries[u.edit_entry].opt.value = u.modal[u.modal_pos]; };
}
def cu_search_key(u: CuUi, k: long) -> void {
    if k == tui.KEY_UP { cu_move(u, -1, len(cu_search_rows(u))); return; };
    if k == tui.KEY_DOWN { cu_move(u, 1, len(cu_search_rows(u))); return; };
    if k == tui.KEY_PGUP { cu_move(u, -5, len(cu_search_rows(u))); return; };
    if k == tui.KEY_PGDN { cu_move(u, 5, len(cu_search_rows(u))); return; };
    if k == CU_ENTER || k == CU_LF {
        let rows = cu_search_rows(u);
        if len(rows) == 0 { cu_note(u, "No matches", false); return; };
        if u.cursor < 0 { u.cursor = 0; }; if u.cursor >= len(rows) { u.cursor = len(rows) - 1; };
        cu_edit_row(u, rows[u.cursor]); return;
    };
    if k == tui.KEY_ESC || k == CU_CTRL_C { cu_close_search(u); return; };
    let r = cu_edit_key(u.query, u.qpos, k);
    if r.used { u.query = r.text; u.qpos = r.pos; u.cursor = 0; };
}
def cu_overlay_key(u: CuUi, k: long) -> void {
    if k == tui.KEY_ESC || k == CU_CTRL_C {
        if u.screen == "edit" { u.entries[u.edit_entry].opt.value = u.edit_old; };
        cu_restore(u); u.status = ""; u.status_bad = false; return;
    };
    if k == CU_ENTER || k == CU_LF {
        if u.screen == "edit" {
            let e = u.entries[u.edit_entry]; e.opt.value = u.input.trim();
            let name = e.section + " › " + e.label; cu_restore(u); cu_note(u, "Updated " + name, false);
        } else { cu_add_step(u); };
        return;
    };
    let r = cu_edit_key(u.input, u.ipos, k); if !r.used { return; };
    u.input = r.text; u.ipos = r.pos;
    if u.screen == "edit" { u.entries[u.edit_entry].opt.value = u.input; };
}
def cu_list_key(u: CuUi, k: long) -> void {
    let rows = cu_rows(u, u.screen); let total = len(rows);
    if u.cursor < 0 { u.cursor = 0; };
    if u.cursor >= total { u.cursor = if total > 0 { total - 1 } else { 0 }; };
    let r: CuRow = if u.cursor < total { rows[u.cursor] } else { { kind: "none", action: "", entry: -1, section: "", personal: false, label: "", summary: "" } };
    if k == tui.KEY_UP { cu_move(u, -1, total); u.status = ""; return; };
    if k == tui.KEY_DOWN { cu_move(u, 1, total); u.status = ""; return; };
    if k == tui.KEY_PGUP { cu_move(u, -5, total); u.status = ""; return; };
    if k == tui.KEY_PGDN { cu_move(u, 5, total); u.status = ""; return; };
    if u.screen == "search" { cu_search_key(u, k); return; };
    if k == tui.KEY_HOME { u.cursor = 0; u.status = ""; return; };
    if k == tui.KEY_END { u.cursor = if total > 0 { total - 1 } else { 0 }; u.status = ""; return; };
    if k == CU_CTRL_S {
        let n = len(cu_changes(u));
        if n > 0 { if cu_save_now(u) { cu_note(u, "Saved " + n as str + (if n == 1 { " change" } else { " changes" }), false); }; }
        else { cu_note(u, "No unsaved changes", false); };
        return;
    };
    if k == 47 { cu_open_search(u); return; };
    if k == 115 {
        if len(cu_changes(u)) > 0 { cu_open_save(u); } else { cu_note(u, "No unsaved changes", false); };
        return;
    };
    if k == 114 { if u.screen == "section" { cu_reset_row(u, r); }; return; };
    if k == tui.KEY_ESC || k == CU_CTRL_C {
        if u.screen == "section" { u.screen = "root"; u.cursor = u.root_cursor; u.status = ""; }
        else if len(cu_changes(u)) > 0 { cu_open_save(u); }
        else { u.running = false; u.exit_code = 0; };
        return;
    };
    if u.screen == "root" {
        if k == CU_ENTER || k == CU_LF || k == tui.KEY_RIGHT {
            if r.kind == "action" { cu_init_project(u); return; };
            if r.kind == "category" {
                u.root_cursor = u.cursor; u.section = r.section; u.cat_personal = r.personal;
                u.screen = "section"; u.cursor = 0; u.status = "";
            };
        };
        return;
    };
    if k == tui.KEY_LEFT { cu_cycle(u, r, -1); return; };
    if k == tui.KEY_RIGHT { cu_cycle(u, r, 1); return; };
    if k == CU_ENTER || k == CU_LF {
        if r.kind == "action" {
            cu_overlay(u, "add", -1);
            if r.action == "add-bin" { u.pending_kind = "bin"; }
            else if r.action == "add-dep" { u.pending_kind = "dependencies"; }
            else { u.pending_kind = "defines"; };
            u.pending_name = ""; u.input = ""; u.ipos = 0;
        } else if r.kind == "option" { cu_edit_row(u, r); };
    };
}
def cu_key(u: CuUi, k: long) -> void {
    if k == tui.KEY_NONE { u.running = false; u.exit_code = 1; return; };
    if u.screen == "parent" || u.screen == "save" || u.screen == "choose" { cu_menu_key(u, k); return; };
    if u.screen == "edit" || u.screen == "add" { cu_overlay_key(u, k); return; };
    cu_list_key(u, k)
}

// ---- main ----------------------------------------------------------------

def config_main(mode: str, dir: str, parent: str) -> long {
    let u: CuUi = {
        mode: mode, dir: dir, parent: parent, project_dir: "", has_project: false,
        entries: [], next_ord: 0, screen: "root", section: "", cat_personal: false,
        cursor: 0, modal: [], modal_pos: 0, query: "", qpos: 0, input: "", ipos: 0,
        edit_entry: -1, edit_old: "", pending_kind: "", pending_name: "",
        prev_screen: "root", prev_section: "", prev_cursor: 0, root_cursor: 0,
        search_screen: "root", search_section: "", search_cursor: 0, status: "",
        status_bad: false, color: false, drawn: 0, rows: 24, cols: 80,
        final_msg: "", running: true, exit_code: 0
    };
    if mode == "user" { cu_load(u, ""); }
    else if fs.is_file(path.join(dir, "y.toml")) {
        u.has_project = true; u.project_dir = dir; cu_load(u, dir);
    } else if parent != "" {
        u.screen = "parent";
        u.modal = ["Configure " + path.basename(parent), "Create a separate project here", "Cancel"];
    } else if mode != "project" { cu_load(u, ""); };

    if !tui.is_tty(0) || !tui.is_tty(1) {
        eprintln("ycc config: interactive mode needs a terminal (use list/get/set for scripts)");
        return 1;
    };
    if !tui.raw_mode() {
        eprintln("ycc config: cannot enter interactive terminal mode");
        return 1;
    };
    tui.hide_cursor(); u.color = cu_colors(u);
    while u.running { cu_render(u); cu_key(u, tui.read_key()); };
    cu_erase(u); tui.show_cursor(); tui.restore();
    if u.final_msg != "" { println(u.final_msg); };
    u.exit_code
}
