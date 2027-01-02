// std/ui/ui_edit.y -- editing the text of a field: caret, selection, words, clipboard,
// undo. The text is worked on in one buffer and becomes a new string only when it
// changed; the caret and the selection's other end live in the field's slot.
import ui_mem as mem;
import ui_event as ev;
import ui_sys as sys;
import ui_text as text;
import { Slot } from "./ui_box.y";

export { History, create, current, activate, shape, load, value, changed, key, type_point, paste, aim, aim_lines, select_word, select_all, show_caret, MAX };

const MAX = 1048576;
let BUF: [byte] = [];
let base = 0;
let n = 0;
let dirty = false;

/** Start editing `s`; false when it is too long to edit. */
def load(s: str) -> bool {
    dirty = false;
    n = 0;
    if len(s) > MAX { return false }
    mem.room(BUF, len(s) + 64);
    base = mem.addr(BUF);
    for i in 0..len(s) { BUF[i] = s[i] }
    n = len(s);
    true
}
def changed() -> bool { dirty }
/** The edited text. */
def value() -> str { from_bytes(BUF[0:n]) }

def limit(s: Slot) -> void {
    if s.caret > n || s.caret < 0 { s.caret = n as i32; }
    if s.mark > n || s.mark < 0 { s.mark = n as i32; }
}
def lo(s: Slot) -> long { min(s.caret as long, s.mark as long) }
def hi(s: Slot) -> long { max(s.caret as long, s.mark as long) }

// -------------------------------------------------------------------- undo ----
//
// Snapshots of one field at a time, in a fixed arena: the oldest go first.

const ROOM = 524288;
type History = {
    data: [byte], at: [long; 128], sizes: [long; 128], caret: [long; 128],
    owner: long, made: long, here: long, run: long, run_time: long, column: long
};
def create() -> History {
    { data: [], at: [0; 128], sizes: [0; 128], caret: [0; 128],
        owner: 0, made: 0, here: 0, run: 0, run_time: 0, column: -1 }
}

let history = create();
def current() -> History { history }
def activate(h: History) -> void { history = h; }

def snapshot(i: long, s: Slot) -> bool {
    if n > ROOM / 4 { return false }
    let at = i == 0 ? 0 : history.at[i - 1] + history.sizes[i - 1];
    if i >= 127 || at + n > ROOM {
        // drop the older half
        let from = i / 2;
        if from == 0 { history.made = 0; history.here = 0; return false }
        let off = history.at[from];
        let to = mem.addr(history.data);
        for k in 0..at - off { mem.store8(to + k, mem.load8(to + off + k)); }
        for k in from..i {
            history.at[k - from] = history.at[k] - off;
            history.sizes[k - from] = history.sizes[k];
            history.caret[k - from] = history.caret[k];
        }
        history.here -= from;
        history.made = history.here;
        return snapshot(i - from, s)
    }
    mem.room(history.data, max(64, at + n));
    let to = mem.addr(history.data) + at;
    for k in 0..n { mem.store8(to + k, BUF[k] as long); }
    history.at[i] = at;
    history.sizes[i] = n;
    history.caret[i] = s.caret as long;
    true
}

// Remember the text before an edit of `kind`; a run of the same kind is one step.
def before(s: Slot, kind: long) -> void {
    if history.owner != s.id { history.owner = s.id; history.made = 0; history.here = 0; history.run = 0; }
    let now = sys.now();
    let same = kind == history.run && kind != 0 && now - history.run_time < 900000;
    history.run = kind;
    history.run_time = now;
    if same && history.here > 0 { return; }
    if snapshot(history.here, s) { history.here++; history.made = history.here; }
}

def recall(i: long, s: Slot) -> void {
    let from = mem.addr(history.data) + history.at[i];
    n = history.sizes[i];
    for k in 0..n { BUF[k] = mem.load8(from + k) as byte }
    s.caret = history.caret[i] as i32;
    s.mark = s.caret;
    dirty = true;
    history.run = 0;
}

def undo(s: Slot) -> void {
    if history.owner != s.id || history.here == 0 { return; }
    // the newest text is only in the buffer: keep it for redo
    if history.here == history.made { if snapshot(history.here, s) { history.made = history.here + 1; } }
    if history.here == 0 { return; }
    history.here--;
    recall(history.here, s);
}
def redo(s: Slot) -> void {
    if history.owner != s.id || history.here + 1 >= history.made { return; }
    history.here++;
    recall(history.here, s);
}

// ------------------------------------------------------------------- edits ----

def erase(s: Slot, from: long, to: long) -> void {
    if to <= from { return; }
    for k in to..n { BUF[from + k - to] = BUF[k] }
    n -= to - from;
    s.caret = from as i32;
    s.mark = from as i32;
    dirty = true;
}

def insert(s: Slot, p: long, k: long, multi: bool) -> void {
    let from = lo(s);
    let to = hi(s);
    if n - (to - from) + k > MAX { return; }
    erase(s, from, to);
    mem.room(BUF, n + k);
    base = mem.addr(BUF);
    let at = s.caret as long;
    let i = n - 1;
    while i >= at { BUF[i + k] = BUF[i]; i--; }
    let put = 0;
    for j in 0..k {
        let c = mem.load8(p + j);
        // one line: newlines become spaces; other control characters are dropped
        if c == 13 { c = -1; }
        else if (c == 10 || c == 9) && !multi { c = 32; }
        else if c < 32 && c != 10 && c != 9 { c = -1; }
        if c >= 0 { BUF[at + put] = c as byte; put++; }
    }
    if put < k { for j in at + k..n + k { BUF[j - (k - put)] = BUF[j] } }
    n += put;
    s.caret = (at + put) as i32;
    s.mark = s.caret;
    dirty = true;
}

let ONE: [byte; 8] = [0; 8];
/** Type the code point c. */
def type_point(s: Slot, c: long, multi: bool) -> void {
    limit(s);
    let k = 1;
    if c < 128 { ONE[0] = c as byte; }
    else if c < 2048 { ONE[0] = (192 | (c >> 6)) as byte; ONE[1] = (128 | (c & 63)) as byte; k = 2; }
    else if c < 65536 {
        ONE[0] = (224 | (c >> 12)) as byte;
        ONE[1] = (128 | ((c >> 6) & 63)) as byte;
        ONE[2] = (128 | (c & 63)) as byte;
        k = 3;
    } else {
        ONE[0] = (240 | (c >> 18)) as byte;
        ONE[1] = (128 | ((c >> 12) & 63)) as byte;
        ONE[2] = (128 | ((c >> 6) & 63)) as byte;
        ONE[3] = (128 | (c & 63)) as byte;
        k = 4;
    }
    before(s, c == 32 ? 2 : 1);
    insert(s, ptr_addr(&ONE[0]), k, multi);
    s.t = sys.now();
}

/** Insert the text of a PASTE event. */
def paste(s: Slot, multi: bool) -> void {
    limit(s);
    before(s, 0);
    insert(s, ev.paste_addr(), ev.paste_len(), multi);
    s.t = sys.now();
}

def select_all(s: Slot) -> void { s.mark = 0 as i32; s.caret = n as i32; }

def select_word(s: Slot) -> void {
    limit(s);
    let i = text.word_left(base, min(s.caret as long + 1, n));
    s.mark = i as i32;
    s.caret = text.word_right(base, n, i) as i32;
}

def go(s: Slot, to: long, keep: bool) -> void {
    s.caret = max(min(to, n), 0) as i32;
    if !keep { s.mark = s.caret; }
}

let f = 0;
let size = 0;
let room = 0;
let lh = 0;

// The line of byte i in wrapped text: its number; its start and end are in L and R.
let L = 0;
let R = 0;
def line_of(i: long) -> long {
    let p = base;
    let end = base + n;
    let k = 0;
    while true {
        let from = p;
        p = n == 0 ? end : text.wrap(p, end, f, size, room);
        let ended = p >= end;
        let newline = ended && n > 0 && mem.load8(end - 1) == 10;
        L = from - base;
        R = ended ? (newline ? n - 1 : n) : (mem.load8(p - 1) == 10 || mem.load8(p - 1) == 32 ? p - 1 : p) - base;
        if i < p - base || (ended && !newline) || p <= from { return k }
        k++;
        if ended { L = n; R = n; return k }
    }
    k
}

// Line number k: its start and end in L and R; false past the last.
def line_at(k: long) -> bool {
    if k < 0 { return false }
    let at = 0;
    for j in 0..k {
        let was = line_of(at);
        if R >= n && !(n > 0 && BUF[n - 1] == 10 && was + 1 == k) { return false }
        // the next line starts after what ended this one
        at = R;
        while at < n && line_of(at) == was { at++; }
        if at >= n && !(n > 0 && BUF[n - 1] == 10) { return false }
    }
    line_of(at) == k
}

/** Lay lines out as the field does: face, size, width of a line (0: one line). */
def shape(face: long, points: long, wide: long, high: long) -> void { f = face; size = points; room = wide; lh = high; }

/** Handle a key: true when it was one of the editor's. */
def key(s: Slot, vk: long, mods: long, multi: bool, secret: bool, page: long) -> bool {
    limit(s);
    let shift = mods & ev.SHIFT != 0;
    let word = mods & (ev.CTRL | ev.ALT) != 0;
    let ctrl = mods & ev.CTRL != 0;
    let c = s.caret as long;
    s.t = sys.now();
    if vk == 0x26 || vk == 0x28 || vk == 0x21 || vk == 0x22 {
        if !multi { return false }
        let k = line_of(c);
        let x = text.width(base + L, c - L, f, size);
        if history.column >= 0 { x = history.column; }
        let by = vk == 0x26 ? -1 : vk == 0x28 ? 1 : vk == 0x21 ? -page : page;
        let to = max(k + by, 0);
        while to > k && !line_at(to) { to--; }
        if to == k { go(s, by < 0 ? 0 : n, shift); }
        else if line_at(to) { go(s, L + text.byte_at(base + L, R - L, f, size, x), shift); }
        history.column = x;
        return true
    }
    match vk {
        0x25 => {
            if c != s.mark && !shift { go(s, lo(s), false); }
            else { go(s, word ? text.word_left(base, c) : c > 0 ? text.back(base + c, base) - base : 0, shift); }
        },
        0x27 => {
            if c != s.mark && !shift { go(s, hi(s), false); }
            else { go(s, word ? text.word_right(base, n, c) : c < n ? text.step(base + c, base + n) - base : n, shift); }
        },
        0x24 => { if multi && !ctrl { line_of(c); go(s, L, shift); } else { go(s, 0, shift); } },
        0x23 => { if multi && !ctrl { line_of(c); go(s, R, shift); } else { go(s, n, shift); } },
        0x08 => {
            before(s, 3);
            if c != s.mark { erase(s, lo(s), hi(s)); }
            else if c > 0 { erase(s, word ? text.word_left(base, c) : text.back(base + c, base) - base, c); }
        },
        0x2e => {
            before(s, 4);
            if c != s.mark { erase(s, lo(s), hi(s)); }
            else if c < n { erase(s, c, word ? text.word_right(base, n, c) : text.step(base + c, base + n) - base); }
        },
        0x0d => {
            if !multi { return false }
            before(s, 0);
            ONE[0] = 10b;
            insert(s, ptr_addr(&ONE[0]), 1, true);
        },
        _ => {
            if !ctrl { return false }
            match vk {
                'A' => select_all(s),
                'C' => { if c != s.mark && !secret { sys.copy(base + lo(s), hi(s) - lo(s)); } },
                'X' => { if c != s.mark && !secret { sys.copy(base + lo(s), hi(s) - lo(s)); before(s, 0); erase(s, lo(s), hi(s)); } },
                'V' => sys.paste(),
                'Z' => { if shift { redo(s); } else { undo(s); } },
                'Y' => redo(s),
                _ => { return false }
            }
        }
    }
    history.column = -1;
    true
}

/** Put the caret at x on the one line of the field; `keep` extends the selection. */
def aim(s: Slot, i: long, keep: bool) -> void {
    limit(s);
    go(s, i, keep);
    s.t = sys.now();
    history.column = -1;
    history.run = 0;
}

/** The byte under x, y of wrapped text. */
def aim_lines(x: long, y: long) -> long {
    let p = base;
    let end = base + n;
    let top = 0;
    while true {
        let from = p;
        p = n == 0 ? end : text.wrap(p, end, f, size, room);
        let ended = p >= end;
        let newline = ended && n > 0 && mem.load8(end - 1) == 10;
        if y < top + lh || (ended && !newline) || p <= from {
            let stop = p > from && mem.load8(p - 1) == 10 ? p - 1 : p;
            let i = text.byte_at(from, stop - from, f, size, x);
            // not on the far side of the space a line was broken at
            if !ended && i == stop - from && stop == p && stop > from { i = text.back(p, from) - from; }
            return from - base + i
        }
        top += lh;
        if ended { return n }
    }
    n
}

/** Scroll the field so that the caret's line shows in a view `view` high. */
def show_caret(s: Slot, view: long) -> void {
    limit(s);
    let y = line_of(s.caret as long) * lh;
    if y < s.ty { s.ty = y as i32; }
    if y + lh > s.ty as long + view { s.ty = (y + lh - view) as i32; }
}
