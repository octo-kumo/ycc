// Screen-reader view of the current frame. Native hosts also need the screen
// bounds for hit testing. See ui_web.js and the AppKit host.
import ui_box as tree;
import ui_draw as draw;
import ui_mem as mem;
import ui_sys as sys;

export { BUTTON, LINK, CHECKBOX, SWITCH, RADIO, TEXTBOX, COMBOBOX, TAB, SLIDER,
    PROGRESS, HEADING, TEXT, STATUS, IMAGE, DIALOG, TABLIST, GROUP, ALERT,
    GRID, ROW, CELL, COLUMN_HEADER, HEADER_ROW, LISTBOX, OPTION, SPLITTER,
    CHECKED, SELECTED, EXPANDED, EXPANDABLE, MULTILINE, SECRET,
    name, describe, checked, expanded, tab_stop, sync };

const BUTTON = 1;
const LINK = 2;
const CHECKBOX = 3;
const SWITCH = 4;
const RADIO = 5;
const TEXTBOX = 6;
const COMBOBOX = 7;
const TAB = 8;
const SLIDER = 9;
const PROGRESS = 10;
const HEADING = 11;
const TEXT = 12;
const STATUS = 13;
const IMAGE = 14;
const DIALOG = 15;
const TABLIST = 16;
const GROUP = 17;
const ALERT = 18;
const GRID = 19;
const ROW = 20;
const CELL = 21;
const COLUMN_HEADER = 22;
const HEADER_ROW = 23;
const LISTBOX = 24;
const OPTION = 25;
const SPLITTER = 26;
const DISABLED = 1;
const FOCUSED = 2;
const CHECKED = 4;
const SELECTED = 8;
const EXPANDED = 16;
const EXPANDABLE = 32;
const MULTILINE = 64;
const SECRET = 128;
const SKIP_TAB = 256;

// Composite widgets expose every item to assistive technology, but only
// their current item to sequential keyboard navigation.
def tab_stop(b: tree.Box) -> bool {
    b.role != OPTION && (b.role != TAB || b.state & SELECTED != 0)
        && (b.role != ROW || b.flags & tree.ROW_STOP != 0)
}

def name(b: tree.Box, s: str) -> void {
    let at = tree.text_room(s);
    if at >= 0 { b.name_at = at as i32; b.name_len = len(s) as i32; }
}

def describe(b: tree.Box, role: long, s: str) -> void {
    b.role = role as u8;
    if s != "" { name(b, s); }
}

def checked(b: tree.Box, on: bool) -> void { b.state = (on ? CHECKED : 0) as u8; }
def expanded(b: tree.Box, open: bool) -> void { b.state = (EXPANDABLE | (open ? EXPANDED : 0)) as u8; }

let nodes: [byte] = [];
let previous = 0;
let previous_count = -1;

def hash_bytes(seed: long, p: long, n: long) -> long {
    let h = seed ^ n;
    for i in 0..n { h = (h ^ mem.load8(p + i)) * 0x100000001b3; }
    h
}

// Eight 64-bit words per node. The last carries a 32-bit ordinal and the
// one-based index of the nearest semantic container in the upper half.
// Names and field values point into this frame's text and are consumed inline.
def sync(focus: long, floor: long) -> void {
    if !sys.hosted() { return; }
    let total = tree.count();
    let native = !sys.on_web();
    mem.room(nodes, total * (native ? 80 : 72));
    let base = mem.addr(nodes);
    let rects = native ? base + total * 64 : 0;
    let values = base + total * (native ? 72 : 64);
    let owners = values + total * 4;
    let count = 0;
    let hash = 0;
    for i in 0..total {
        let b = tree.box(i);
        let role = b.role as long;
        let parent = b.parent >= 0 ? b.parent as long : b.anchor as long;
        let owner = parent >= 0 ? mem.load32(owners + parent * 4) : 0;
        let group = role == DIALOG || role == TABLIST || role == GROUP || role == GRID || role == ROW || role == HEADER_ROW
            || role == LISTBOX || role == COMBOBOX || (role == TEXTBOX && b.state & EXPANDABLE != 0);
        mem.store32(owners + i * 4, group && b.z >= floor ? count + 1 : owner);
        if role == 0 || b.z < floor { continue }
        let flags = b.state as long;
        if b.flags & tree.DISABLED != 0 { flags = flags | DISABLED; }
        if !tab_stop(b) { flags = flags | SKIP_TAB; }
        if b.id == focus { flags = flags | FOCUSED; }
        let p = tree.text_at(b.name_at as long);
        let n = b.name_len as long;
        let v = 0;
        let k = 0;
        if role == TEXTBOX {
            if b.iw != draw.HINT && flags & SECRET == 0 {
                v = tree.text_at(b.text as long);
                k = b.len as long;
            }
        } else if role == SLIDER || role == PROGRESS || role == SPLITTER {
            v = values + count * 4;
            let part = b.percent as long;
            if part == 100 { mem.store8(v, '1'); k++; }
            if part >= 10 { mem.store8(v + k, '0' + (part / 10) % 10); k++; }
            mem.store8(v + k, '0' + part % 10);
            k++;
        } else if role == COMBOBOX && b.first >= 0 {
            let child = tree.box(b.first as long);
            v = tree.text_at(child.text as long);
            k = child.len as long;
        }
        if n == 0 && role != TEXTBOX { p = tree.text_at(b.text as long); n = b.len as long; }
        let at = base + count * 64;
        mem.poke(at, b.id);
        mem.poke(at + 8, role);
        mem.poke(at + 16, flags);
        mem.poke(at + 24, p);
        mem.poke(at + 32, n);
        mem.poke(at + 40, v);
        mem.poke(at + 48, k);
        let meta = (b.ordinal as long & 0xffffffff) | (owner << 32);
        mem.poke(at + 56, meta);
        hash = tree.mix_id(hash, b.id);
        hash = tree.mix_id(hash, role | (flags << 8));
        hash = tree.mix_id(hash, meta);
        hash = hash_bytes(hash_bytes(hash, p, n), v, k);
        if native {
            // In device pixels. The host maps to screen coordinates at query time.
            let rect = max(0, b.vx0 as long) | (max(0, b.vy0 as long) << 16)
                | (max(0, b.vx1 as long) << 32) | (max(0, b.vy1 as long) << 48);
            mem.poke(rects + count * 8, rect);
            hash = tree.mix_id(hash, rect);
        }
        count++;
    }
    if count != previous_count || hash != previous {
        sys.semantics(base, count, rects);
        previous = hash;
        previous_count = count;
    }
}
