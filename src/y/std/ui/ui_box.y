// std/ui/ui_box.y -- the two memories of ui: boxes, which live for one frame, and
// slots, which remember an element from frame to frame.
//
// A program describes its whole window every frame, and each element it names is a
// Box in a flat array, parents before children. What must survive (scroll offsets,
// a caret, how far a hover has faded in) is in a Slot found by the element's id:
// the hash of its parent's id, what kind of thing it is, and which one of its kind
// it is among its siblings (or the key it was given). A slot whose element was not
// in the last frame is forgotten, so closing a page frees what it remembered.
//
// The previous frame's boxes are kept: input is resolved against what was on screen.
import ui_mem as mem;

export { Box, Slot, box, old, slot, count, old_count, begin, placed, make, down, up, top, depth, layer,
    link_last, text_put, text_put_at, text_at, text_room, find, pass, sweep, layers, layer_at, mix_id, crowded,
    FIT, FIXED, PERCENT, GROW, COLUMN, ROW, GRID, STACK, START, CENTER, END, STRETCH, BETWEEN,
    CLICK, FOCUS, SCROLL_X, SCROLL_Y, CLIP, FLOAT, LAYER, WRAP, DISABLED, TYPING, NO_HIT, MODAL,
    ELLIPSIS, NO_WRAP, SPIN, HOVER, ITALIC, UNDERLINE, STRIKE, SIZED, HOT_EDGE, LINK, ACTIVE, ROW_STOP, ROOT, FILL_OVER, cell };

type Box = packed {
    id: i64,
    slot: i32, parent: i32, first: i32, last: i32, next: i32,
    flags: u32,
    dir: u8, main: u8, cross: u8, own: u8,      // axis, justify, align, align of itself
    mw: u8, mh: u8, talign: u8, cursor: u8,
    face: u8, opacity: u8, shadow: u8, cols: u8,
    place: u8, kind: u8, z8: u16,
    sw: i32, sh: i32,                           // the size asked for, as mw and mh say
    minw: i32, maxw: i32, minh: i32, maxh: i32,
    pl: i32, pt: i32, pr: i32, pb: i32, gap: i32,
    ax: i32, ay: i32,                           // offset of a FLOAT box
    x: i32, y: i32, w: i32, h: i32,             // where it ended up, 26.6 device px
    fw: i32, fh: i32, lw: i32, kh: i32,         // natural size, least width, least height
    cw: i32, ch: i32,                           // content size
    bg: u32, bg2: u32, bgh: u32, fg: u32, bc: u32,
    r0: u16, r1: u16, r2: u16, r3: u16, bw: u16, lh: u16,
    size: i32, text: i32, len: i32, advance: i32, // one-line width, -1 for a paragraph
    role: u8, state: u8, percent: u8,
    ordinal: i32,                               // heading level, grid row count or row number
    name_at: i32, name_len: i32,                // accessible name, in T like text
    image: i64, iw: i32, ih: i32,
    cmd: i32, cmds: i32, anchor: i32, z: i32,
    vx0: i32, vy0: i32, vx1: i32, vy1: i32      // what of it was visible, whole px
};

type Slot = packed {
    id: i64, seen: i64,
    x: i32, y: i32, w: i32, h: i32,             // where the element was last drawn
    sx: i32, sy: i32, tx: i32, ty: i32,         // scroll: now, and where it is heading
    cw: i32, ch: i32,                           // the size of what scrolls
    hot: i32, act: i32, on: i32, foc: i32,      // 0..1024, eased
    hover: i64, since: i64,                     // the last pass it was hovered; when that began
    caret: i32, mark: i32, open: i32, born: i32,
    v: i64, t: i64,
    count: i32, count_pass: i32
};

// sizes
const FIT = 0;
const FIXED = 1;
const PERCENT = 2;
const GROW = 3;
// directions
const COLUMN = 0;
const ROW = 1;
const GRID = 2;
const STACK = 3;
// alignment
const START = 0;
const CENTER = 1;
const END = 2;
const STRETCH = 3;
const BETWEEN = 4;
// flags
const CLICK = 1;
const FOCUS = 2;
const SCROLL_X = 4;
const SCROLL_Y = 8;
const CLIP = 16;
const FLOAT = 32;           // out of the flow, at ax, ay in its parent
const LAYER = 64;           // a root of its own above the page
const WRAP = 128;
const DISABLED = 256;
const TYPING = 512;         // takes text
const NO_HIT = 1024;        // the pointer goes through it
const MODAL = 2048;
const ELLIPSIS = 4096;
const NO_WRAP = 8192;
const SPIN = 16384;
const HOVER = 32768;        // has a hover colour
const ITALIC = 65536;
const UNDERLINE = 131072;
const STRIKE = 262144;
const SIZED = 524288;       // described from its size: describe again when that changes
const HOT_EDGE = 1048576;
const LINK = 2097152;
const ACTIVE = 4194304;
const ROW_STOP = 8388608;   // the one rendered row reached by Tab in a data grid

/** The kind of a layer that covers the window: it fades in without moving. */
const FILL_OVER = 24;

/** The box of the window itself. */
const ROOT = 0;

// rounded up: both are cleared a word at a time
const BOX = (sizeof(Box) + 7) / 8 * 8;
const SLOT = (sizeof(Slot) + 7) / 8 * 8;

let A: [byte] = [];
A = mem.zeros(1024 * BOX);
let B: [byte] = [];
B = mem.zeros(1024 * BOX);
let flip = 0;
let cur = 0;
cur = mem.addr(A);
let prev = 0;
prev = mem.addr(B);
let n = 0;
let n_old = 0;
let cap = 1024;
let over = false;
let turn = 0;
let laid = false;

let T: [byte] = [];                     // the text of this frame
T = mem.zeros(65536);
let tn = 0;

const KINDS_PER_SCOPE = 40;
let OPEN: [long] = [];
let KINDS: [long] = [];                 // per open container, how many of each kind
let d = -1;
let LAYERS: [long] = [];
let nl = 0;

def box(i: long) -> Box { let p: *Box = ptr_from(cur + i * BOX); p }
def old(i: long) -> Box { let p: *Box = ptr_from(prev + i * BOX); p }
def count() -> long { n }
def old_count() -> long { n_old }
/** Counts passes over the program's window description. */
def pass() -> long { turn }
def layers() -> long { nl }
def layer_at(i: long) -> long { LAYERS[i] }
def depth() -> long { d }
def top() -> long { OPEN[max(d, 0)] }

// ------------------------------------------------------------------- slots ----

let S: [byte] = [];
S = mem.zeros(2048 * SLOT);
let slots = 2048;
let used = 0;
let sbase = 0;
sbase = mem.addr(S);

def slot(i: long) -> Slot { let p: *Slot = ptr_from(sbase + i * SLOT); p }

/** The slot of an id; one that was not seen in the last pass starts afresh. */
def find(id: long) -> long {
    let k = (id ^ (id >>> 23)) & (slots - 1);
    let tries = 0;
    while tries < slots {
        let s = slot(k);
        if s.id == id {
            if s.seen < turn - 1 { wipe(k); let t = slot(k); t.id = id; t.seen = turn; }
            else { s.seen = turn; }
            return k
        }
        if s.id == 0 { break }
        k = (k + 1) & (slots - 1);
        tries++;
    }
    // full tables are swept between passes; until then the last slot is shared
    if used + 1 < slots { used++; let s = slot(k); s.id = id; }
    let s = slot(k);
    s.seen = turn;
    k
}

def wipe(i: long) -> void {
    let p: *long = ptr_from(sbase + i * SLOT);
    for k in 0..SLOT / 8 { *p = 0; p += 1; }
}

let KEEP: [byte] = [];
KEEP = mem.zeros(2048 * SLOT);

// Rebuild the table without the slots of elements that are gone, twice as large
// when most are still in use.
def sweep() -> void {
    if used * 2 < slots { return; }
    let live = 0;
    for i in 0..slots { let s = slot(i); if s.id != 0 && s.seen >= turn - 1 { live++; } }
    let old_slots = slots;
    mem.room(KEEP, old_slots * SLOT);
    copy_words(mem.addr(KEEP), sbase, old_slots * SLOT / 8);
    if live * 3 > slots { slots *= 2; mem.room(S, slots * SLOT); sbase = mem.addr(S); }
    let p: *long = ptr_from(sbase);
    for k in 0..slots * SLOT / 8 { *p = 0; p += 1; }
    used = 0;
    let from = mem.addr(KEEP);
    for i in 0..old_slots {
        let q: *Slot = ptr_from(from + i * SLOT);
        let s: Slot = q;
        if s.id != 0 && s.seen >= turn - 1 {
            let k = (s.id ^ (s.id >>> 23)) & (slots - 1);
            while slot(k).id != 0 { k = (k + 1) & (slots - 1) }
            copy_words(sbase + k * SLOT, from + i * SLOT, SLOT / 8);
            used++;
        }
    }
}

def copy_words(to: long, from: long, words: long) -> void {
    let a: *long = ptr_from(to);
    let b: *long = ptr_from(from);
    let k = words;
    while k > 0 { *a = *b; a += 1; b += 1; k--; }
}

// ------------------------------------------------------------------- boxes ----

def mix_id(a: long, b: long) -> long {
    let h = (a ^ (b * 0x9e3779b97f4a7c1)) * 0x100000001b3 + 0x1b873593;
    h = h ^ (h >>> 29);
    h == 0 ? 1 : h
}

/** True when the last pass did not fit: boxes or text were dropped. */
def crowded() -> bool { over }

/** This pass has been laid out: input can be resolved against it. */
def placed() -> void { laid = true; }

/** Start a pass. The boxes of the last one become the old ones, unless they never
got a place because the program was asked to describe them again. */
def begin() -> void {
    turn++;
    if over {
        // between passes is the only time anything may move
        over = false;
        mem.room(A, len(A) * 2);
        mem.room(B, len(B) * 2);
        mem.room(T, len(T) * 2);
        cap = len(A) / BOX;
    }
    if laid { flip = 1 - flip; n_old = n; }
    laid = false;
    cur = flip == 0 ? mem.addr(A) : mem.addr(B);
    prev = flip == 0 ? mem.addr(B) : mem.addr(A);
    n = 0;
    tn = 0;
    d = -1;
    nl = 0;
}

/** A new box, the last child of the open container. `key` -1 counts siblings. */
def make(kind: long, key: long) -> long {
    let i = add(kind, key, d < 0 ? -1 : top());
    if d >= 0 { link(top(), i); }
    i
}

def add(kind: long, key: long, parent: long) -> long {
    if n >= cap { over = true; n = cap - 1; }
    let i = n;
    n++;
    let p: *long = ptr_from(cur + i * BOX);
    for k in 0..BOX / 8 { *p = 0; p += 1; }
    let b = box(i);
    b.kind = kind as u8;
    b.parent = parent as i32;
    b.first = -1 as i32;
    b.last = -1 as i32;
    b.next = -1 as i32;
    b.anchor = -1 as i32;
    b.face = 255 as u8;
    b.opacity = 255 as u8;
    b.own = 255 as u8;
    b.maxw = 0x7fffffff as i32;
    b.maxh = 0x7fffffff as i32;
    let at = parent < 0 ? 1 : box(parent).id;
    b.z = parent < 0 ? 0 as i32 : box(parent).z;
    b.id = identity(at, kind, key);
    b.slot = find(b.id) as i32;
    i
}

// Explicit keys and positional siblings have separate namespaces, also for cells.
def identity(parent: long, kind: long, key: long) -> long {
    if key != -1 { return mix_id(mix_id(parent, -kind - 1), key) }
    let c = d * KINDS_PER_SCOPE + kind;
    let ordinal = KINDS[c];
    KINDS[c] = ordinal + 1;
    mix_id(mix_id(parent, kind + 1), ordinal)
}

/** A slot without a box, for state a program keeps in the tree. */
def cell(kind: long, key: long) -> long {
    find(identity(box(top()).id, kind, key))
}

def link(parent: long, i: long) -> void {
    let p = box(parent);
    if p.last >= 0 { let l = box(p.last as long); l.next = i as i32; } else { p.first = i as i32; }
    p.last = i as i32;
}

/** The last child added to the open container, or -1. */
def link_last() -> long { d < 0 ? -1 : box(top()).last as long }

/** Open box i: what is made next goes inside it. */
def down(i: long) -> void {
    d++;
    if d == len(OPEN) {
        // A component may live in a per-frame region; the stack outlives it.
        heap {
            OPEN += i;
            for k in 0..KINDS_PER_SCOPE { KINDS += 0; }
        }
    } else {
        OPEN[d] = i;
        for k in d * KINDS_PER_SCOPE..(d + 1) * KINDS_PER_SCOPE { KINDS[k] = 0 }
    }
}

def up() -> void { if d > 0 { d--; } }

/** A box above the page, placed against `anchor`; it is not in the open container,
but its id is, so the same popup in two places is two popups. */
def layer(kind: long, key: long, anchor: long) -> long {
    let i = add(kind, key, d < 0 ? -1 : top());
    let b = box(i);
    b.flags = (b.flags | LAYER) as u32;
    b.anchor = anchor as i32;
    b.parent = -1 as i32;
    if nl == len(LAYERS) { heap { LAYERS += i; } } else { LAYERS[nl] = i; }
    nl++;
    b.z = nl as i32;
    i
}

// -------------------------------------------------------------------- text ----

/** Keep a copy of `s` for this frame and make it the text of box i. */
def text_put(i: long, s: str) -> void { text_put_at(i, text_room(s), len(s)); }
def text_put_at(i: long, at: long, k: long) -> void {
    let b = box(i);
    b.text = at as i32;
    b.len = (at < 0 ? 0 : k) as i32;
}

/** Copy `s` into the frame's text: its offset, or -1 when there is no room. */
def text_room(s: str) -> long {
    let k = len(s);
    if tn + k + 8 > len(T) { over = true; return -1 }
    let at = tn;
    let to = mem.addr(T) + at;
    for i in 0..k { let q: *byte = ptr_from(to + i); *q = s[i]; }
    tn += k;
    at
}

def text_at(off: long) -> long { mem.addr(T) + off }
