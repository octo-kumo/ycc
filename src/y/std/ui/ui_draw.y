// std/ui/ui_draw.y -- from laid-out boxes to quads: colours eased between their states,
// shadows, text, fields with a caret, canvas pictures, scroll bars.
import ui_mem as mem;
import ui_font as font;
import ui_paint as paint;
import ui_text as text;
import { Box, Slot, box, slot, count, pass, layers, layer_at, text_at, LAYER, SCROLL_X, SCROLL_Y, CLIP, WRAP, DISABLED, TYPING, ELLIPSIS, NO_WRAP, SPIN, HOVER, ITALIC, UNDERLINE, STRIKE, NO_HIT, FOCUS, CENTER, END, FILL_OVER, TEXTURE, HOT_EDGE, LINK, ACTIVE, BACKDROP } from "./ui_box.y";

export { ink, mix, fade, inherit, tree, lift, moving, scrolling, look, colours, command, command_last, commands, commands_begin, commands_full, commands_grow, TEXT_CMD,
    caret_index, shown_index, reduce_motion, BARE, HINT, SECRET, Batch, create, current, activate };

let still = false;
def reduce_motion(on: bool) -> void { still = on; }

/** What a field shows, in Box.iw: its text, its hint, or a dot per character. */
const BARE = 0;
const HINT = 1;
const SECRET = 2;

// ----------------------------------------------------------------- colours ----
//
// Programs write 0xAARRGGBB (0xFF = opaque, 0x00 = transparent);
// quads want R G B A bytes (0xAABBGGRR).

/** A program's 0xAARRGGBB color as R G B A bytes. Zero means "no colour". */
def ink(c: long) -> long { ((c >> 16) & 255) | (c & 0xff00) | ((c & 255) << 16) | (c & 0xff000000) }

/** Between R G B A colours a and b, t in 0..1024. */
def mix(a: long, b: long, t: long) -> long {
    if t <= 0 { return a }
    if t >= 1024 { return b }
    let aa = a >>> 24;
    let ba = b >>> 24;
    if aa == 0 { return (b & 0xffffff) | ((ba * t / 1024) << 24) }
    if ba == 0 { return (a & 0xffffff) | ((aa * (1024 - t) / 1024) << 24) }
    // weigh the colours by what each contributes
    let al = aa * (1024 - t) + ba * t;
    let k = ba * t * 256 / max(al, 1);
    let r = ((a & 255) * (256 - k) + (b & 255) * k) >> 8;
    let g = (((a >> 8) & 255) * (256 - k) + ((b >> 8) & 255) * k) >> 8;
    let l = (((a >> 16) & 255) * (256 - k) + ((b >> 16) & 255) * k) >> 8;
    r | (g << 8) | (l << 16) | ((al / 1024) << 24)
}

/** The colour at `op`/255 of its opacity. */
def fade(c: long, op: long) -> long { op >= 255 ? c : (c & 0xffffff) | (((c >>> 24) * op / 255) << 24) }

// ---------------------------------------------------- what the frame is like ----

let zoom = 64;
let now = 0;                            // us
let dt = 0;
let press = 0;                          // ids
let focus = 0;
let ring_on = false;
let bar_drag = 0;
let c_text = 0;
let c_accent = 0;
let c_faint = 0;
let c_select = 0;
let is_dark = false;
let win_w = 0;
let win_h = 0;
type Batch = { data: [byte], n: long, over: bool, animating: bool, gliding: bool };
def create(cap: long) -> Batch {
    { data: mem.zeros(cap * paint.QUAD), n: 0, over: false, animating: false, gliding: false }
}

let batch = create(1024);
def current() -> Batch { batch }
def activate(b: Batch) -> void { batch = b; }

/** True when something is still easing: draw again soon. */
def moving() -> bool { batch.animating }
/** True when a scroll offset is still changing. */
def scrolling() -> bool { batch.gliding }

def look(scale: long, w: long, h: long, time: long, step: long, pressed: long, focused: long, ring: bool, bar: long) -> void {
    zoom = scale;
    win_w = w;
    win_h = h;
    now = time;
    dt = step;
    press = pressed;
    focus = focused;
    ring_on = ring;
    bar_drag = bar;
}

/** The theme's colours; set before `inherit`. */
def colours(fg: long, accent: long, faint: long, dark: bool) -> void {
    c_text = ink(fg);
    c_accent = ink(accent);
    c_faint = ink(faint);
    c_select = (c_accent & 0xffffff) | (dark ? 0x70000000 : 0x40000000);
    is_dark = dark;
}

/** Settle what boxes take from the box around them: colour, face, size. */
def inherit(size: long) -> void {
    for i in 0..count() {
        let b = box(i);
        let up = b.parent as long;
        if up < 0 {
            if b.fg == 0 { b.fg = c_text as u32; }
            if b.face == 255 { b.face = font.REGULAR as u8; }
            if b.size == 0 { b.size = size as i32; }
        } else {
            let p = box(up);
            if b.fg == 0 { b.fg = p.fg; }
            if b.face == 255 { b.face = p.face; }
            if b.size == 0 { b.size = p.size; }
            b.flags = (b.flags | (p.flags & (DISABLED | NO_HIT))) as u32;
        }
        if b.lh == 0 { b.lh = text.line_height(b.size as long) as u16; }
    }
}

// Move v towards 1024 or 0: most of the way in `ms`.
def ease(v: long, on: bool, ms: long) -> long {
    let to = on ? 1024 : 0;
    if still || v == to { return to }
    let k = min(dt * 3 / ms, 1024);     // dt us over ms, in 1/1024, for three time constants
    let next = v + (to - v) * k / 1024 + (to > v ? 12 : -12);
    if on ? next >= 1012 : next <= 12 { return to }
    batch.animating = true;
    next
}

def glide(v: long, to: long) -> long {
    if still || v == to { return to }
    // The children have already been placed at v. Even the last step must
    // schedule a layout before this surface can go idle.
    batch.gliding = true;
    let next = v + (to - v) * min(dt * 3 / 110, 1024) / 1024;
    if abs(to - next) < 48 { return to }
    batch.animating = true;
    next == v ? v + (to > v ? 32 : -32) : next
}

// ---------------------------------------------------------------- pictures ----
//
// A canvas's drawing is kept as quads in its own coordinates until the canvas has a
// place. TEXT_CMD is a run of text rather than a quad.

const TEXT_CMD = 100;

def commands_begin() -> void { batch.n = 0; }
def commands() -> long { batch.n }
def commands_full() -> bool { batch.over }
def commands_grow() -> void { mem.room(batch.data, len(batch.data) * 2); batch.over = false; }
def command_at(i: long) -> paint.Quad { let q: *paint.Quad = ptr_from(mem.addr(batch.data) + i * paint.QUAD); q }

/** The command made last. */
def command_last() -> paint.Quad { command_at(max(batch.n - 1, 0)) }

/** Room for one more canvas command, zeroed. */
def command(kind: long) -> paint.Quad {
    if (batch.n + 1) * paint.QUAD > len(batch.data) { batch.over = true; batch.n--; }
    let q = paint.init(mem.addr(batch.data) + batch.n * paint.QUAD, kind);
    batch.n++;
    q
}

// ------------------------------------------------------------------- boxes ----

def rect(x: long, y: long, w: long, h: long, c: long, r: long, x0: long, y0: long, x1: long, y1: long) -> void {
    if c >>> 24 == 0 || w <= 0 || h <= 0 { return; }
    let q = paint.push(paint.RECT);
    q.x = x as i32;
    q.y = y as i32;
    q.w = w as i32;
    q.h = h as i32;
    q.c0 = c as u32;
    q.c1 = c as u32;
    let k = min(r, min(w, h) / 2) as u16;
    q.r0 = k;
    q.r1 = k;
    q.r2 = k;
    q.r3 = k;
    clip(q, x0, y0, x1, y1);
}

def clip(q: paint.Quad, x0: long, y0: long, x1: long, y1: long) -> void {
    q.cx0 = x0 as i16;
    q.cy0 = y0 as i16;
    q.cx1 = x1 as i16;
    q.cy1 = y1 as i16;
}

def ring(x: long, y: long, w: long, h: long, c: long, bw: long, r: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let q = paint.push(paint.RECT);
    q.x = x as i32;
    q.y = y as i32;
    q.w = w as i32;
    q.h = h as i32;
    q.bc = c as u32;
    q.bw = bw as u16;
    let k = min(r, min(w, h) / 2) as u16;
    q.r0 = k;
    q.r1 = k;
    q.r2 = k;
    q.r3 = k;
    clip(q, x0, y0, x1, y1);
}

def shadow(b: Box, y: long, drop: long, blur: long, strength: long, solid: bool, x0: long, y0: long, x1: long, y1: long) -> void {
    let q = paint.push(paint.SHADOW);
    q.x = b.x;
    q.y = (y + drop * zoom) as i32;
    q.w = b.w;
    q.h = b.h;
    q.c0 = (strength << 24) as u32;
    q.r0 = b.r0;
    q.p0 = (blur * zoom) as i32;
    if solid {
        // the box covers this much of its own shadow
        let r = max(max(b.r0 as long, b.r1 as long), max(b.r2 as long, b.r3 as long));
        let w = (b.w as long - r) >> 6;
        let h = (b.h as long - r) >> 6;
        if w > 0 && h > 0 {
            q.p1 = 1 as i32;
            q.u = max((b.x as long + r / 2) >> 6, 0) as u16;
            q.v = max((y + r / 2) >> 6, 0) as u16;
            q.uw = w as u16;
            q.uh = h as u16;
        }
    }
    clip(q, x0, y0, x1, y1);
}

// What is being dragged: drawn faintly in its place, and in full above everything,
// where the pointer has taken it.
let lift_id = 0;
let lift_x = 0;
let lift_y = 0;
let lifted = -1;
let aloft = false;
def lift(id: long, dx: long, dy: long) -> void { lift_id = id; lift_x = dx; lift_y = dy; }

def carry(i: long, dx: long, dy: long) -> void {
    let b = box(i);
    b.x = (b.x as long + dx) as i32;
    b.y = (b.y as long + dy) as i32;
    let c = b.first as long;
    while c >= 0 { carry(c, dx, dy); c = box(c).next as long; }
}

// The pointer goes through box i and what is in it, to what it may be dropped on.
def unhand(i: long) -> void {
    let b = box(i);
    b.vx1 = b.vx0;
    let c = b.first as long;
    while c >= 0 { unhand(c); c = box(c).next as long; }
}

/** Draw the page, then the layers over it. */
def tree() -> void {
    lifted = -1;
    batch.animating = false;
    batch.gliding = false;
    let w = (win_w + 63) >> 6;
    let h = (win_h + 63) >> 6;
    draw(0, 0, 0, w, h, 255, 0);
    for i in 0..layers() {
        let b = box(layer_at(i));
        let s = slot(b.slot as long);
        s.born = ease(s.born as long, true, 90) as i32;
        let t = s.born as long;
        draw(layer_at(i), 0, 0, w, h, 255 * t / 1024, b.kind == FILL_OVER ? 0 : -((1024 - t) * 6 * zoom / 1024));
    }
    if lifted >= 0 {
        let b = box(lifted);
        let flat = b.shadow;
        if b.bg >>> 24 == 255 { b.shadow = max(b.shadow as long, 3) as u8; }
        aloft = true;
        carry(lifted, lift_x, lift_y);
        draw(lifted, 0, 0, w, h, 240, 0);
        carry(lifted, -lift_x, -lift_y);
        aloft = false;
        b.shadow = flat;
        unhand(lifted);
    }
}

def draw(i: long, cx0: long, cy0: long, cx1: long, cy1: long, above: long, dy: long) -> void {
    let b = box(i);
    let s = slot(b.slot as long);
    let x = b.x as long;
    let y = b.y as long + dy;
    let w = b.w as long;
    let h = b.h as long;
    let x0 = max(x >> 6, cx0);
    let y0 = max(y >> 6, cy0);
    let x1 = min((x + w + 63) >> 6, cx1);
    let y1 = min((y + h + 63) >> 6, cy1);
    if b.kind == TEXTURE { b.ih = y as i32; }
    b.vx0 = x0 as i32;
    b.vy0 = y0 as i32;
    b.vx1 = x1 as i32;
    b.vy1 = y1 as i32;
    let seen = x0 < x1 && y0 < y1;
    let clips = b.flags & (SCROLL_X | SCROLL_Y | CLIP) != 0;
    if !seen && (clips || b.first < 0) { return; }
    let op = above * b.opacity as long / 255;
    if b.flags & DISABLED != 0 && (b.parent < 0 || box(b.parent as long).flags & DISABLED == 0) { op = op * 45 / 100; }
    if op == 0 { return; }
    if lift_id != 0 && b.id == lift_id && !aloft { lifted = i; op = op * 30 / 100; }

    // the surface
    let bg = b.bg as long;
    if b.flags & HOVER != 0 && b.flags & DISABLED == 0 {
        s.hot = ease(s.hot as long, s.hover == pass(), 45) as i32;
        s.act = ease(s.act as long, press == b.id && s.hover == pass(), 30) as i32;
        bg = mix(bg, b.bgh as long, s.hot as long);
        if s.act > 0 { bg = mix(bg, is_dark ? 0xffffffff : 0xff000000, s.act as long * 7 / 100); }
    }
    let edge = b.bc as long;
    if b.flags & (HOT_EDGE | DISABLED) == HOT_EDGE { edge = mix(edge, c_accent, s.hot as long); }
    let bw = b.bw as long;
    if b.flags & TYPING != 0 || s.foc > 0 {
        s.foc = ease(s.foc as long, focus == b.id && (ring_on || b.flags & TYPING != 0), 60) as i32;
        if b.flags & TYPING != 0 { edge = mix(edge, c_accent, s.foc as long); }
    } else if focus == b.id && ring_on { s.foc = ease(0, true, 60) as i32; }
    if b.shadow > 0 && op > 0 {
        let solid = op == 255 && bg >>> 24 == 255 && b.bg2 == 0;
        let k = (is_dark ? 3 : 1) * op;
        if b.shadow == 1 { shadow(b, y, 2, 8, 16 * k / 255, solid, cx0, cy0, cx1, cy1); }
        else if b.shadow == 2 { shadow(b, y, 1, 3, 13 * k / 255, solid, cx0, cy0, cx1, cy1); shadow(b, y, 5, 16, 15 * k / 255, solid, cx0, cy0, cx1, cy1); }
        else { shadow(b, y, 2, 6, 15 * k / 255, solid, cx0, cy0, cx1, cy1); shadow(b, y, 14, 40, 38 * k / 255, solid, cx0, cy0, cx1, cy1); }
    }
    if seen && (bg >>> 24 != 0 || (bw > 0 && edge >>> 24 != 0) || b.bg2 != 0) {
        let q = paint.push(paint.RECT);
        q.x = x as i32;
        q.y = y as i32;
        q.w = w as i32;
        q.h = h as i32;
        q.c0 = fade(bg, op) as u32;
        q.c1 = q.c0;
        if b.bg2 != 0 {
            let lift = s.hot as long * 12 / 100;
            q.c0 = fade(mix(b.bg as long, 0xffffffff, lift), op) as u32;
            q.c1 = fade(mix(b.bg2 as long, 0xffffffff, lift), op) as u32;
            q.p1 = b.z8 as i32;
        }
        q.bc = fade(edge, op) as u32;
        q.bw = bw as u16;
        let most = min(w, h) / 2;
        q.r0 = min(b.r0 as long, most) as u16;
        q.r1 = min(b.r1 as long, most) as u16;
        q.r2 = min(b.r2 as long, most) as u16;
        q.r3 = min(b.r3 as long, most) as u16;
        clip(q, x0, y0, x1, y1);
    }
    if b.flags & ACTIVE != 0 && seen {
        let t = max(2 * zoom >> 6 << 6, 64);
        rect(x, y + h - t, w, t, fade(c_accent, op), 0, cx0, cy0, cx1, cy1);
    }
    if b.image != 0 && seen {
        let q = paint.push(b.image < 0 ? paint.EXTERNAL : paint.IMAGE);
        q.x = x as i32;
        q.y = y as i32;
        q.w = w as i32;
        q.h = h as i32;
        let most = min(w, h) / 2;
        if b.image < 0 {
            q.p0 = (-b.image as long) as i32;
            q.p1 = b.iw;
            q.r1 = min(b.r1 as long, most) as u16;
            q.r2 = min(b.r2 as long, most) as u16;
            q.r3 = min(b.r3 as long, most) as u16;
        } else {
            let k = b.image as long - 1;
            q.u = paint.image_x(k) as u16;
            q.v = paint.image_y(k) as u16;
            q.uw = paint.image_w(k) as u16;
            q.uh = paint.image_h(k) as u16;
        }
        q.c0 = (0xffffff | (op << 24)) as u32;
        q.r0 = min(b.r0 as long, most) as u16;
        clip(q, x0, y0, x1, y1);
    }
    let ink_in = clips ? 1 : 0;
    let kx0 = ink_in == 1 ? x0 : cx0;
    let ky0 = ink_in == 1 ? y0 : cy0;
    let kx1 = ink_in == 1 ? x1 : cx1;
    let ky1 = ink_in == 1 ? y1 : cy1;
    if b.flags & TYPING != 0 { typing(b, s, y, op, x0, y0, x1, y1); }
    else if b.len > 0 { words(b, y, op, kx0, ky0, kx1, ky1); }
    if b.cmds > 0 {
        if b.flags & BACKDROP == 0 { picture(b, y, op, kx0, ky0, kx1, ky1); }
        else if seen { picture(b, y, op, x0, y0, x1, y1); }
    }
    if b.flags & SPIN != 0 {
        if !still { batch.animating = true; }
        let turn = still ? 0 : now / 13 & 0xffff;
        arc(x, y, w, max(w / 9, 96), 0, 0xfffe, fade((b.fg as long & 0xffffff) | 0x30000000, op), x0, y0, x1, y1);
        arc(x, y, w, max(w / 9, 96), turn, 0x4800, fade(b.fg as long, op), x0, y0, x1, y1);
    }
    let c = b.first as long;
    while c >= 0 {
        draw(c, kx0, ky0, kx1, ky1, op, dy);
        c = box(c).next as long;
    }
    if b.flags & (SCROLL_X | SCROLL_Y) != 0 { bars(b, s, y, op, x0, y0, x1, y1); }
    if s.foc > 0 && b.flags & FOCUS != 0 {
        // a ring just outside the box
        let c0 = (c_accent & 0xffffff) | ((s.foc as long * 255 / 1024) << 24);
        let t = max(2 * zoom >> 6 << 6, 64);
        let gap = t;
        let r = b.r0 == 0 ? 0 : b.r0 as long + gap + t;
        ring(x - gap - t, y - gap - t, w + (gap + t) * 2, h + (gap + t) * 2, fade(c0, op), t, r, cx0, cy0, cx1, cy1);
    }
}

def arc(x: long, y: long, side: long, thick: long, start: long, sweep: long, c: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let q = paint.push(paint.ARC);
    q.x = x as i32;
    q.y = y as i32;
    q.w = side as i32;
    q.h = side as i32;
    q.c0 = c as u32;
    q.p0 = thick as i32;
    q.p1 = ((start & 0xffff) | (sweep << 16)) as i32;
    clip(q, x0, y0, x1, y1);
}

def words(b: Box, y: long, op: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let f = b.face as long;
    let size = b.size as long;
    let lh = b.lh as long;
    let c = fade(b.fg as long, op);
    let left = b.x as long + b.pl as long;
    let room = b.w as long - b.pl as long - b.pr as long;
    let at = text_at(b.text as long);
    let end = at + b.len as long;
    let base = text.baseline(f, size, lh);
    let top = y + b.pt as long;
    let italic = b.flags & ITALIC != 0;
    let fixed = b.flags & (NO_WRAP | ELLIPSIS) != 0;
    let fits = b.advance >= 0 && b.advance <= room + 32;
    if fixed || fits {
        let spare = b.h as long - b.pt as long - b.pb as long - lh;
        if fixed && spare > 0 { top += spare / 2 >> 6 << 6; }
        let n = b.len as long;
        let k = !fits && b.flags & ELLIPSIS != 0 ? text.fit(at, n, f, size, room + 32) : n;
        let x = left;
        if b.talign != 0 && k == n {
            let slack = room - (b.advance >= 0 ? b.advance as long : text.width(at, n, f, size));
            x += b.talign == CENTER ? slack / 2 : slack;
        }
        let stop = text.draw(at, k, f, size, x, top + base, c, italic, k < n, x0, y0, x1, y1);
        marks(b, x, stop, top + base, c, x0, y0, x1, y1);
        return;
    }
    let more = true;
    while more {
        let from = at;
        at = text.wrap(at, end, f, size, room + 32);
        if (top >> 6) < y1 && ((top + lh) >> 6) >= y0 {
            let x = left;
            let wide = text.line_width();
            if b.talign != 0 { x += b.talign == CENTER ? (room - wide) / 2 : room - wide; }
            let stop = text.draw(from, text.line_end() - from, f, size, x, top + base, c, italic, false, x0, y0, x1, y1);
            marks(b, x, stop, top + base, c, x0, y0, x1, y1);
        }
        top += lh;
        more = at < end && at > from;
    }
}

def marks(b: Box, from: long, to: long, base: long, c: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let thick = max(b.size as long / 14 >> 6 << 6, 64);
    if b.flags & LINK != 0 { rect(from, base + 3 * zoom, to - from, max(zoom, thick), (c & 0xff000000) | (c_accent & 0xffffff), 0, x0, y0, x1, y1); }
    else if b.flags & UNDERLINE != 0 { rect(from, base + max(b.size as long / 9 >> 6 << 6, 64), to - from, thick, c, 0, x0, y0, x1, y1); }
    if b.flags & STRIKE != 0 { rect(from, base - (b.size as long * 5 / 16 >> 6 << 6), to - from, thick, c, 0, x0, y0, x1, y1); }
}

// ------------------------------------------------------------------ fields ----

/** Where byte i of a field's text is in what the field shows, and back. A secret
shows a three-byte dot per character. */
def shown_index(p: long, i: long, how: long) -> long {
    if how != SECRET { return i }
    let k = 0;
    for j in 0..i { if mem.load8(p + j) & 0xc0 != 0x80 { k++; } }
    k * 3
}
def caret_index(p: long, n: long, shown: long, how: long) -> long {
    if how != SECRET { return shown }
    let k = shown / 3;
    let i = 0;
    while i < n && k > 0 {
        i++;
        while i < n && mem.load8(p + i) & 0xc0 == 0x80 { i++; }
        k--;
    }
    i
}

def typing(b: Box, s: Slot, y: long, op: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let f = b.face as long;
    let size = b.size as long;
    let lh = b.lh as long;
    let left = b.x as long + b.pl as long;
    let room = b.w as long - b.pl as long - b.pr as long;
    let at = text_at(b.text as long);
    let n = b.len as long;
    let here = focus == b.id;
    let hint = b.iw == HINT;
    let caret = hint ? 0 : min(b.ax as long, n);
    let mark = hint ? 0 : min(b.ay as long, n);
    let lo = min(caret, mark);
    let hi = max(caret, mark);
    let base = text.baseline(f, size, lh);
    let c = fade(hint ? c_faint : b.fg as long, op);
    let kx0 = max(x0, (left >> 6) - 1);
    let kx1 = min(x1, ((left + room) >> 6) + 1);
    // the caret blinks from the moment it last moved
    let since = now - s.t as long;
    let lit = here && (still || since % 1060000 < 580000);
    let cw = max(3 * zoom / 2 >> 6 << 6, 64);
    if b.flags & WRAP == 0 {
        let cx = text.width(at, caret, f, size);
        let whole = b.advance >= 0 ? b.advance as long : text.width(at, n, f, size);
        // keep the caret inside
        let sx = s.sx as long;
        if here {
            if cx - sx > room - cw { sx = cx - room + cw; }
            if cx < sx { sx = cx; }
        } else { sx = 0; }
        sx = max(min(sx, whole + cw - room), 0);
        s.sx = sx as i32;
        let top = y + (b.h as long - lh) / 2 >> 6 << 6;
        if here && lo != hi {
            let a = text.width(at, lo, f, size);
            let z = text.width(at, hi, f, size);
            rect(left - sx + a, top, z - a, lh, fade(c_select, op), 3 * zoom, kx0, y0, kx1, y1);
        }
        text.draw(at, n, f, size, left - sx, top + base, c, false, false, kx0, y0, kx1, y1);
        if lit { rect((left - sx + cx) >> 6 << 6, top + 64, cw, lh - 128, fade(c_accent, op), 0, kx0, y0, kx1 + 1, y1); }
        s.cw = left as i32;
        return;
    }
    let sy = s.sy as long >> 6 << 6;
    let top = y + b.pt as long - sy;
    let p = at;
    let end = at + n;
    let more = true;
    while more {
        let from = p;
        p = n == 0 ? end : text.wrap(p, end, f, size, room + 32);
        let last = p >= end && !(n > 0 && mem.load8(end - 1) == 10 && p > from);
        let stop = last ? end : p;
        if (top >> 6) < y1 && ((top + lh) >> 6) >= y0 {
            let a = max(lo, from - at);
            let z = min(hi, stop - at);
            if here && a < z {
                let ax = text.width(from, a - (from - at), f, size);
                let zx = text.width(from, z - (from - at), f, size);
                rect(left + ax, top, max(zx - ax, 5 * zoom), lh, fade(c_select, op), 0, x0, y0, x1, y1);
            }
            text.draw(from, text.line_end() - from, f, size, left, top + base, c, false, false, x0, y0, x1, y1);
            let inside = caret >= from - at && (caret < stop - at || last);
            if lit && inside {
                let cx = text.width(from, caret - (from - at), f, size);
                rect(min(left + cx, left + room - cw) >> 6 << 6, top + 64, cw, lh - 128, fade(c_accent, op), 0, x0, y0, x1, y1);
            }
        }
        top += lh;
        more = !last && p > from;
        // the empty line after a final newline
        if more && p >= end {
            if lit && caret == n { rect(left, top + 64, cw, lh - 128, fade(c_accent, op), 0, x0, y0, x1, y1); }
            more = false;
        }
    }
}

// ----------------------------------------------------------------- canvas ----

def picture(b: Box, y: long, op: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let x = b.x as long;
    for k in b.cmd as long..b.cmd as long + b.cmds as long {
        let c = command_at(k);
        if c.kind == TEXT_CMD {
            let f = c.uw as long;
            let size = c.p1 as long;
            let at = text_at(c.p0 as long);
            let n = c.u as long;
            let left = x + c.x as long;
            let wide = c.uh > 0 ? text.width(at, n, f, size) : 0;
            text.draw(at, n, f, size, left - (c.uh == CENTER ? wide / 2 : wide), y + c.y as long, fade(c.c0 as long, op), false, false, x0, y0, x1, y1);
        } else {
            let q = paint.append(c);
            q.x = (q.x as long + x) as i32;
            q.y = (q.y as long + y) as i32;
            if op < 255 {
                q.c0 = fade(q.c0 as long, op) as u32;
                q.c1 = fade(q.c1 as long, op) as u32;
                q.bc = fade(q.bc as long, op) as u32;
            }
            clip(q, x0, y0, x1, y1);
        }
    }
}

// ------------------------------------------------------------- scroll bars ----

def bars(b: Box, s: Slot, y: long, op: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let to_y = s.ty as long;
    let to_x = s.tx as long;
    s.sy = glide(s.sy as long, to_y) as i32;
    s.sx = glide(s.sx as long, to_x) as i32;
    let tall = b.ch as long;
    let view = b.h as long;
    let held = bar_drag == b.id;
    let stay = held || s.sy != to_y || s.sx != to_x || s.hover == pass();
    s.on = ease(s.on as long, stay, stay ? 60 : 260) as i32;
    if s.on == 0 { return; }
    let c = (c_text & 0xffffff) | (((held ? 120 : 70) * s.on as long / 1024) << 24);
    let thick = 6 * zoom >> 6 << 6;
    let gap = 3 * zoom >> 6 << 6;
    if b.flags & SCROLL_Y != 0 && tall > view + 64 {
        let track = view - gap * 2;
        let size = max(track * view / tall, 28 * zoom);
        let at = (track - size) * s.sy as long / (tall - view);
        rect(b.x as long + b.w as long - thick - gap, (y + gap + at) >> 6 << 6, thick, size, fade(c, op), thick / 2, x0, y0, x1, y1);
    }
    let wide = b.cw as long;
    let across = b.w as long;
    if b.flags & SCROLL_X != 0 && wide > across + 64 {
        let track = across - gap * 2;
        let size = max(track * across / wide, 28 * zoom);
        let at = (track - size) * s.sx as long / (wide - across);
        rect((b.x as long + gap + at) >> 6 << 6, y + b.h as long - thick - gap, size, thick, fade(c, op), thick / 2, x0, y0, x1, y1);
    }
}
