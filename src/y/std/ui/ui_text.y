// std/ui/ui_text.y -- runs of text: how wide they are, where their lines break, and
// which byte is under the pointer. A run is UTF-8 at an address; lengths are 26.6
// device pixels.
import ui_mem as mem;
import ui_font as font;
import ui_paint as paint;

export { step, point, back, width, measure, widest_word, single_line, wrap, line_end, line_width, byte_at, draw, fit, line_height, baseline, word_left, word_right };

let cp = 0;
/** The code point `step` read. */
def point() -> long { cp }

/** Read the code point at p: the address after it. Bad bytes read as U+FFFD. */
def step(p: long, end: long) -> long {
    let c = mem.load8(p);
    if c < 128 { cp = c; return p + 1 }
    let more = c >= 0xf0 && c < 0xf8 ? 3 : c >= 0xe0 ? 2 : c >= 0xc2 ? 1 : 0;
    if more == 0 || c >= 0xf8 || p + more >= end + (more == 0 ? 1 : 0) { cp = 0xfffd; return p + 1 }
    let v = c & (0x3f >> more);
    for i in 1..more + 1 {
        let d = mem.load8(p + i);
        if d & 0xc0 != 0x80 { cp = 0xfffd; return p + 1 }
        v = (v << 6) | (d & 0x3f);
    }
    cp = v;
    p + more + 1
}

/** The start of the character that ends at p. */
def back(p: long, start: long) -> long {
    let q = p - 1;
    while q > start && mem.load8(q) & 0xc0 == 0x80 { q--; }
    max(q, start)
}

// Large type is set a little tighter, as its designers intend.
def tracking(f: long, size: long) -> long { f == font.MONO || size < 1280 ? 0 : -(size * min(size - 1200, 1600) / 80000) }

let pen = 0;
let last = -1;
let last_face = -1;
// Move the pen over the code point `cp`: the glyph's face and index.
def advance(f: long, size: long) -> long {
    if cp == 9 {
        let g = font.face_glyph(f, 32);
        pen += font.advance(g >> 32, g & 0xffffffff, size) * 4;
        last = -1;
        return g
    }
    let fg = font.face_glyph(f, cp);
    let fc = fg >> 32;
    let g = fg & 0xffffffff;
    if last >= 0 && last_face == fc { pen += font.kern(fc, last, g, size) + tracking(f, size); }
    last = g;
    last_face = fc;
    fg
}

def leave(fg: long, size: long) -> void { if cp != 9 { pen += font.advance(fg >> 32, fg & 0xffffffff, size); } }

/** The width of n bytes on one line. */
def width(p: long, n: long, f: long, size: long) -> long {
    pen = 0;
    last = -1;
    let at = p;
    let end = p + n;
    while at < end { at = step(at, end); let g = advance(f, size); leave(g, size); }
    pen
}

// The same labels recur in most descriptions. Store the bytes, not a pointer
// into the frame arena: it is reused even when the next frame changes the text.
const SHORT = 96;
let RUNS: [byte] = [];
RUNS = mem.zeros(512 * (SHORT + 24));
let word = 0;
let single = false;
def widest_word() -> long { word }
def single_line() -> bool { single }

/** Widest line and widest word in one pass. Cache only small runs; compare
the entire key, including the bytes, on a hit. */
def measure(p: long, n: long, f: long, size: long) -> long {
    let entry = 0;
    let tag = (size << 16) | (f << 8) | n;
    if n <= SHORT {
        let hash = tag;
        for i in 0..n { hash = (hash ^ mem.load8(p + i)) * 0x100000001b3; }
        entry = mem.addr(RUNS) + ((hash ^ (hash >>> 32)) & 511) * (SHORT + 24);
        if mem.peek(entry) == tag {
            let i = 0;
            while i < n && mem.load8(entry + 24 + i) == mem.load8(p + i) { i++; }
            if i == n {
                let saved = mem.peek(entry + 16);
                single = saved >= 0;
                word = saved >= 0 ? saved : ~saved;
                return mem.peek(entry + 8)
            }
        }
    }
    pen = 0;
    last = -1;
    word = 0;
    single = true;
    let best = 0;
    let start = 0;
    let fresh = true;
    let at = p;
    let end = p + n;
    while at < end {
        at = step(at, end);
        let space = cp == 32 || cp == 9;
        if space || cp == 10 || cp >= 0x3000 {
            if !fresh { word = max(word, pen - start); }
            fresh = true;
        }
        if cp == 10 {
            single = false;
            best = max(best, pen);
            pen = 0;
            last = -1;
        } else {
            let g = advance(f, size);
            if fresh && !space { start = pen; fresh = false; }
            leave(g, size);
            if space && at == end { single = false; }
        }
    }
    if !fresh { word = max(word, pen - start); }
    best = max(best, pen);
    if entry != 0 {
        mem.poke(entry, tag);
        mem.poke(entry + 8, best);
        mem.poke(entry + 16, single ? word : ~word);
        for i in 0..n { mem.store8(entry + 24 + i, mem.load8(p + i)); }
    }
    best
}

let l_end = 0;
let l_width = 0;
/** Where the line `wrap` measured ends, and its width, without trailing spaces. */
def line_end() -> long { l_end }
def line_width() -> long { l_width }

/** Measure the line that starts at p, at most `room` wide: where the next starts. */
def wrap(p: long, end: long, f: long, size: long, room: long) -> long {
    pen = 0;
    last = -1;
    let at = p;
    let brk = 0;                        // after the last place a break is allowed
    let brk_end = 0;
    let brk_w = 0;
    let solid = p;                      // after the last visible character
    let solid_w = 0;
    while at < end {
        let next = step(at, end);
        if cp == 10 { l_end = solid; l_width = solid_w; return next }
        let wide = cp >= 0x2e80 && cp < 0xffef;
        if wide && at > p { brk = at; brk_end = solid; brk_w = solid_w; }
        let g = advance(f, size);
        leave(g, size);
        if cp == 32 || cp == 9 { brk = next; brk_end = solid; brk_w = solid_w; }
        else {
            if pen > room && at > p {
                if brk == 0 { l_end = at; l_width = solid_w; return at }
                l_end = brk_end;
                l_width = brk_w;
                return brk
            }
            solid = next;
            solid_w = pen;
            if cp == '-' || cp == '/' { brk = next; brk_end = solid; brk_w = solid_w; }
        }
        at = next;
    }
    l_end = solid;
    l_width = solid_w;
    end
}

/** How many of n bytes fit in `room`, leaving space for an ellipsis if not all do. */
def fit(p: long, n: long, f: long, size: long, room: long) -> long {
    if width(p, n, f, size) <= room { return n }
    let dots = width_of(0x2026, f, size);
    pen = 0;
    last = -1;
    let at = p;
    let end = p + n;
    while at < end {
        let next = step(at, end);
        let g = advance(f, size);
        leave(g, size);
        if pen + dots > room { return at - p }
        at = next;
    }
    n
}

def width_of(c: long, f: long, size: long) -> long {
    let g = font.face_glyph(f, c);
    font.advance(g >> 32, g & 0xffffffff, size)
}

/** The byte offset nearest to x on a line of n bytes. */
def byte_at(p: long, n: long, f: long, size: long, x: long) -> long {
    pen = 0;
    last = -1;
    let at = p;
    let end = p + n;
    while at < end {
        let from = pen;
        let next = step(at, end);
        let g = advance(f, size);
        leave(g, size);
        if x < (from + pen) / 2 { return at - p }
        at = next;
    }
    n
}

def is_word(c: long) -> bool { (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c >= 128 }

/** The word boundaries before and after offset i. */
def word_left(p: long, i: long) -> long {
    let at = i;
    while at > 0 && !is_word(mem.load8(p + at - 1)) { at--; }
    while at > 0 && is_word(mem.load8(p + at - 1)) { at--; }
    at
}
def word_right(p: long, n: long, i: long) -> long {
    let at = i;
    while at < n && !is_word(mem.load8(p + at)) { at++; }
    while at < n && is_word(mem.load8(p + at)) { at++; }
    at
}

/** The usual distance between baselines, in whole pixels. */
def line_height(size: long) -> long { (size * (size > 1500 ? 80 : size > 1200 ? 86 : 94) / 64 + 32) / 64 * 64 }

/** The baseline of a line `lh` high, from its top. */
def baseline(f: long, size: long, lh: long) -> long {
    let a = font.ascent(f, size);
    let d = font.descent(f, size);
    ((lh - a - d) / 2 + a + 32) / 64 * 64
}

/** Draw n bytes with the pen at x, y (the baseline) in R G B A colour c. */
def draw(p: long, n: long, f: long, size: long, x: long, y: long, c: long, italic: bool, dots: bool, cx0: long, cy0: long, cx1: long, cy1: long) -> long {
    if c >>> 24 == 0 || size < 64 { return x }
    pen = x;
    last = -1;
    let at = p;
    let end = p + n;
    let more = dots;
    while at < end || more {
        if at < end { at = step(at, end); } else { cp = 0x2026; more = false; }
        let fg = advance(f, size);
        if cp >= 0x1f000 && fg >> 32 == font.HOST_FACE { emoji(cp, size, y, c, cx0, cy0, cx1, cy1); }
        else if cp > 32 && pen < cx1 * 64 {
            let sub = (pen & 63) >> 4;
            let s = font.slot(fg >> 32, fg & 0xffffffff, size, sub, italic);
            if s >= 0 && font.slot_w(s) > 0 {
                let gx = (pen >> 6) + font.slot_dx(s);
                let gy = (y >> 6) + font.slot_dy(s);
                let w = font.slot_w(s);
                let h = font.slot_h(s);
                if gx < cx1 && gx + w > cx0 && gy < cy1 && gy + h > cy0 {
                    let q = paint.push(paint.GLYPH);
                    q.x = (gx << 6) as i32;
                    q.y = (gy << 6) as i32;
                    q.w = (w << 6) as i32;
                    q.h = (h << 6) as i32;
                    q.u = font.slot_x(s) as u16;
                    q.v = font.slot_y(s) as u16;
                    q.uw = w as u16;
                    q.uh = h as u16;
                    q.c0 = c as u32;
                    q.cx0 = cx0 as i16;
                    q.cy0 = cy0 as i16;
                    q.cx1 = cx1 as i16;
                    q.cy1 = cy1 as i16;
                }
            }
        }
        leave(fg, size);
    }
    pen
}

// An emoji is a small picture, which only the browser can make.
def emoji(c: long, size: long, y: long, ink: long, cx0: long, cy0: long, cx1: long, cy1: long) -> void {
    let key = (c << 24) | (size << 2) | 3;
    let at = paint.image_find(key);
    if at < 0 {
        let r = font.host_draw(c, size, true);
        if r == 0 { return; }
        let w = r & 4095;
        at = paint.image_put(key, font.host_pixels(), w, w, w, w);
        if at < 0 { return; }
    }
    let w = paint.image_w(at);
    let q = paint.push(paint.IMAGE);
    // placed as host_draw places it: centred on the advance, the baseline at 0.72
    q.x = (((pen >> 6) + ((size >> 6) - w) / 2) << 6) as i32;
    q.y = (((y >> 6) - (w * 72 + 50) / 100) << 6) as i32;
    q.w = (w << 6) as i32;
    q.h = (w << 6) as i32;
    q.u = paint.image_x(at) as u16;
    q.v = paint.image_y(at) as u16;
    q.uw = w as u16;
    q.uh = w as u16;
    q.c0 = (0xffffff | (ink & 0xff000000)) as u32;
    q.cx0 = cx0 as i16;
    q.cy0 = cy0 as i16;
    q.cx1 = cx1 as i16;
    q.cy1 = cy1 as i16;
}
