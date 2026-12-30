// std/ui/ui_event.y -- the input queue every window system fills and ui drains.
//
// An event is a kind and four numbers. Coordinates are device pixels.
export { NONE, KEY, TEXT, MOVE, BUTTON, WHEEL, RESIZE, FOCUS, CLOSE, EXPOSE, PASTE, ACCESS,
    LEFT, RIGHT, MIDDLE, SHIFT, CTRL, ALT, SUPER,
    push, next, waiting, kind, a, b, c, d, paste_begin, paste_byte, paste_addr, paste_len, paste_took, PASTE_MAX };

const NONE = 0;
const KEY = 1;          // key, down, mods, repeat (Windows virtual-key numbers everywhere)
const TEXT = 2;         // code point, mods
const MOVE = 3;         // x, y
const BUTTON = 4;       // x, y, button, down
const WHEEL = 5;        // x, y, dx, dy: 1/64 pixels to scroll by, positive is down / right
const RESIZE = 6;       // width, height, scale (64 is 100%)
const FOCUS = 7;        // gained
const CLOSE = 8;
const EXPOSE = 9;
const PASTE = 10;       // the text is at paste_addr(), paste_len() bytes
const ACCESS = 11;      // element id low/high words, 0 focus or 1 activate

const LEFT = 1;
const RIGHT = 2;
const MIDDLE = 4;

const SHIFT = 1;
const CTRL = 2;
const ALT = 4;
const SUPER = 8;

const SLOTS = 512;
let Q: [long; 2560] = [0; 2560];
let head = 0;
let tail = 0;
let k = 0;
let v0 = 0;
let v1 = 0;
let v2 = 0;
let v3 = 0;

/** Queue an event. Mouse moves in a row become one; when the queue is full the
newest events are dropped. */
def push(what: long, p0 = 0, p1 = 0, p2 = 0, p3 = 0) -> void {
    if (what == MOVE || what == RESIZE) && tail > head {
        let at = (tail - 1) % SLOTS * 5;
        if Q[at] == what { tail--; }
    }
    if tail - head >= SLOTS { return; }
    let i = tail % SLOTS * 5;
    Q[i] = what;
    Q[i + 1] = p0;
    Q[i + 2] = p1;
    Q[i + 3] = p2;
    Q[i + 4] = p3;
    tail++;
}

/** Take the next event; read it with kind(), a(), b(), c(), d(). */
def next() -> bool {
    if head == tail { k = NONE; return false }
    let i = head % SLOTS * 5;
    k = Q[i];
    v0 = Q[i + 1];
    v1 = Q[i + 2];
    v2 = Q[i + 3];
    v3 = Q[i + 4];
    head++;
    true
}

/** The kind of the event `next` would return, NONE when there is none. */
def waiting() -> long { head == tail ? NONE : Q[head % SLOTS * 5] }
def kind() -> long { k }
def a() -> long { v0 }
def b() -> long { v1 }
def c() -> long { v2 }
def d() -> long { v3 }

// ------------------------------------------------------------- pasted text ----

import ui_mem as mem;

const PASTE_MAX = 1048576;
let BUF: [byte] = [];
let used = 0;

def paste_begin() -> void {
    used = 0;
    mem.room(BUF, PASTE_MAX);
}
def paste_byte(v: long) -> void { if used < PASTE_MAX { BUF[used] = v as byte; used++; } }
/** `n` bytes were written at paste_addr() directly. */
def paste_took(n: long) -> void { used = max(min(n, PASTE_MAX), 0); }
def paste_addr() -> long { mem.addr(BUF) }
def paste_len() -> long { used }
