// std/ui/ui_event.y -- the input queue every window system fills and ui drains.
//
// An event is a kind and four numbers. Coordinates are device pixels.
export { NONE, KEY, TEXT, MOVE, BUTTON, WHEEL, RESIZE, FOCUS, CLOSE, EXPOSE, PASTE, ACCESS, DROP,
    LEFT, RIGHT, MIDDLE, SHIFT, CTRL, ALT, SUPER,
    Queue, create, activate, current, enqueue, wheel,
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
const DROP = 12;        // files were dropped; read them with ui.dropped_files()

const LEFT = 1;
const RIGHT = 2;
const MIDDLE = 4;

const SHIFT = 1;
const CTRL = 2;
const ALT = 4;
const SUPER = 8;

const SLOTS = 512;
type Queue = {
    items: [long; 2560], head: long, tail: long,
    tag: long, v0: long, v1: long, v2: long, v3: long,
    buffer: [byte], used: long
};

def create() -> Queue {
    { items: [0; 2560], head: 0, tail: 0, tag: 0, v0: 0, v1: 0, v2: 0, v3: 0, buffer: [], used: 0 }
}

let queue = create();
def current() -> Queue { queue }
def activate(q: Queue) -> void { queue = q; }

/** Queue an event. Mouse moves in a row become one; when the queue is full the
newest events are dropped. */
def push(what: long, p0 = 0, p1 = 0, p2 = 0, p3 = 0) -> void {
    enqueue(queue, what, p0, p1, p2, p3);
}

def enqueue(q: Queue, what: long, p0 = 0, p1 = 0, p2 = 0, p3 = 0) -> void {
    if (what == MOVE || what == RESIZE) && q.tail > q.head {
        let at = (q.tail - 1) % SLOTS * 5;
        if q.items[at] == what { q.tail--; }
    }
    if q.tail - q.head >= SLOTS { return; }
    let i = q.tail % SLOTS * 5;
    q.items[i] = what;
    q.items[i + 1] = p0;
    q.items[i + 2] = p1;
    q.items[i + 3] = p2;
    q.items[i + 4] = p3;
    q.tail++;
}

// Synthetic movement and wheel events may arrive in one batch. The pointer
// of the last completed frame then need not be where the wheel was scrolled.
def wheel(q: Queue, x: long, y: long, dy: long) -> void {
    let i = q.tail;
    while i > q.head {
        i--;
        let at = i % SLOTS * 5;
        let kind = q.items[at];
        if kind == MOVE || kind == BUTTON || kind == WHEEL {
            enqueue(q, WHEEL, q.items[at + 1], q.items[at + 2], 0, dy * 64);
            return;
        }
    }
    enqueue(q, WHEEL, x, y, 0, dy * 64);
}

/** Take the next event; read it with kind(), a(), b(), c(), d(). */
def next() -> bool {
    if queue.head == queue.tail { queue.tag = NONE; return false }
    let i = queue.head % SLOTS * 5;
    queue.tag = queue.items[i];
    queue.v0 = queue.items[i + 1];
    queue.v1 = queue.items[i + 2];
    queue.v2 = queue.items[i + 3];
    queue.v3 = queue.items[i + 4];
    queue.head++;
    true
}

/** The kind of the event `next` would return, NONE when there is none. */
def waiting() -> long { queue.head == queue.tail ? NONE : queue.items[queue.head % SLOTS * 5] }
def kind() -> long { queue.tag }
def a() -> long { queue.v0 }
def b() -> long { queue.v1 }
def c() -> long { queue.v2 }
def d() -> long { queue.v3 }

// ------------------------------------------------------------- pasted text ----

import ui_mem as mem;

const PASTE_MAX = 1048576;

def paste_begin() -> void {
    queue.used = 0;
    mem.room(queue.buffer, PASTE_MAX);
}
def paste_byte(v: long) -> void { if queue.used < PASTE_MAX { queue.buffer[queue.used] = v as byte; queue.used++; } }
/** `n` bytes were written at paste_addr() directly. */
def paste_took(n: long) -> void { queue.used = max(min(n, PASTE_MAX), 0); }
def paste_addr() -> long { mem.addr(queue.buffer) }
def paste_len() -> long { queue.used }
