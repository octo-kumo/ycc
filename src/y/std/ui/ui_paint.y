// std/ui/ui_paint.y -- what a frame looks like: a list of 64-byte quads, and the
// software renderer that turns it into pixels.
//
// Every backend draws the same list with the same formulas (ui/shader.glsl is this
// file's `shade_*` for a GPU), one instanced quad per entry, in order. A quad is a
// rounded rectangle with a border and a gradient, a soft shadow, a glyph from the
// atlas, an image, a line, an arc or the area under a slope. Coordinates are 26.6
// device pixels, colours are R G B A bytes with straight alpha.
//
// The software renderer redraws only the 64-pixel tiles whose quads changed since
// the last frame, so an idle or lightly animated window costs next to nothing.
import std.math;
import ui_mem as mem;

export { Quad, QUAD, RECT, SHADOW, GLYPH, IMAGE, LINE, ARC, AREA,
    begin, init, push, append, count, list_addr, overflow, grow, full, at, EXTERNAL,
    Quads, create, current, activate, raster, image_generation, image_revision, image_synced,
    soft_size, soft_frame, soft_pixels, soft_forget, damage_count, damage_x0, damage_y0, damage_x1, damage_y1,
    image_addr, image_dirty, image_clean, image_y0, image_y1, image_used_y1, image_find, image_put, image_reset,
    image_x, image_y, image_w, image_h, image_rows, IMAGES };

/** One primitive. See the constants below for what each kind reads. */
type Quad = packed {
    x: i32, y: i32, w: i32, h: i32,             // 26.6 px
    cx0: i16, cy0: i16, cx1: i16, cy1: i16,     // clip rectangle, whole pixels
    u: u16, v: u16, uw: u16, uh: u16,           // atlas rectangle, texels
    c0: u32, c1: u32, bc: u32,                  // fill, gradient end, border
    r0: u16, r1: u16, r2: u16, r3: u16,         // radii tl tr br bl, 26.6
    bw: u16, kind: u16,                         // border width 26.6
    p0: i32, p1: i32
};

const QUAD = 64;
const RECT = 0;         // c0 -> c1 along p1 (0 down, 1 across), border bc of bw, radii
const SHADOW = 1;       // of the rounded rectangle x y w h: c0, blur extent p0 (26.6)
const GLYPH = 2;        // the coverage at u v uw uh, in c0; x y are whole pixels
const IMAGE = 3;        // the image texels u v uw uh stretched over it, alpha of c0, radii
const LINE = 4;         // from x,y to x+w,y+h, width p0, round ends, c0
const ARC = 5;          // ring inscribed in the square: width p0, p1 = start | sweep << 16
// in 1/65536 turns from 12 o'clock; bw 1 = flat ends (a pie)
const AREA = 6;         // under the slope from y+p0 (left) to y+p1 (right), c0 -> c1 down
const EXTERNAL = 7;     // p0 = texture slot or raw GL name, flip Y when p1 != 0

// ---------------------------------------------------------------- the list ----

type Quads = { data: [byte], cap: long, n: long, over: bool, external: bool };
def create(cap: long) -> Quads { { data: mem.zeros(cap * QUAD), cap, n: 0, over: false, external: false } }

let quads = create(4096);
def current() -> Quads { quads }
def activate(q: Quads) -> void { quads = q; }

def begin() -> void { quads.n = 0; quads.over = false; quads.external = false; }
def count() -> long { quads.n }
def list_addr() -> long { ptr_addr(&quads.data[0]) }
/** True when quads were dropped for lack of room: grow, then build again. */
def overflow() -> bool { quads.over }
def full() -> bool { quads.n >= quads.cap }

/** Double the room. Only between frames: quads move. */
def grow() -> void {
    mem.room(quads.data, len(quads.data) * 2);
    quads.cap = len(quads.data) / QUAD;
    quads.over = false;
}

def at(i: long) -> Quad { let q: *Quad = ptr_from(ptr_addr(&quads.data[0]) + i * QUAD); q }

// A canvas command and a paint entry are both one 64-byte Quad. Use
// fixed offsets for these hot stores instead of walking a pointer per word.
type QuadWords = packed { a: long, b: long, c: long, d: long, e: long, f: long, g: long, h: long };

def init(addr: long, kind: long) -> Quad {
    let z: *QuadWords = ptr_from(addr);
    z.a = 0; z.b = 0; z.c = 0; z.d = 0;
    z.e = 0; z.f = 0; z.g = 0; z.h = 0;
    let q: *Quad = ptr_from(addr);
    q.kind = kind as u16;
    q
}

// When the list is full reuse its last entry until the growth pass.
def next_addr(kind: long) -> long {
    if kind == EXTERNAL { quads.external = true; }
    if quads.n >= quads.cap { quads.over = true; quads.n = quads.cap - 1; }
    let a = ptr_addr(&quads.data[0]) + quads.n * QUAD;
    quads.n++;
    a
}

/** Room for one more quad, zeroed. */
def push(kind: long) -> Quad { init(next_addr(kind), kind) }

/** Replay a recorded command without first clearing the destination. */
def append(c: Quad) -> Quad {
    let a = next_addr(c.kind as long);
    let dst: *QuadWords = ptr_from(a);
    let src: *QuadWords = ptr_from(ptr_addr(c));
    dst.a = src.a; dst.b = src.b; dst.c = src.c; dst.d = src.d;
    dst.e = src.e; dst.f = src.f; dst.g = src.g; dst.h = src.h;
    let q: *Quad = ptr_from(a);
    q
}

// ------------------------------------------------------------------ images ----
//
// Images live in one RGBA texture, already scaled to the size they are drawn at,
// so a GPU and the software renderer both copy texels one to one.

/** The image atlas is IMAGES x IMAGES texels, premultiplied R G B A. */
const IMAGES = 2048;
let IMG: [byte] = [];
let IK: [long; 512] = [0; 512];
let IW: [long; 512] = [0; 512];
let images = 0;
let ix = 0;
let iy = 0;
let ih = 0;
let iy0 = IMAGES;
let iy1 = 0;
let ifull = false;
let generation = 0;
let revision = 0;
let synced = 0;

def image_generation() -> long { generation }
def image_revision() -> long { revision }
def image_synced() -> long { synced }

def image_addr() -> long { len(IMG) == 0 ? 0 : mem.addr(IMG) }
def image_rows(first: long, end: long) -> [byte] { IMG[first * IMAGES * 4:end * IMAGES * 4] }
def image_used_y1() -> long { iy + ih }
def image_dirty() -> bool { iy0 < iy1 }
def image_y0() -> long { iy0 }
def image_y1() -> long { iy1 }
def image_clean() -> void { iy0 = IMAGES; iy1 = 0; synced = revision; }
def image_x(s: long) -> long { IW[s] & 4095 }
def image_y(s: long) -> long { (IW[s] >> 12) & 4095 }
def image_w(s: long) -> long { (IW[s] >> 24) & 4095 }
def image_h(s: long) -> long { (IW[s] >> 36) & 4095 }

def image_find(key: long) -> long {
    let k = (key * 0x9e3779b97f4a7c1 >>> 24) & 511;
    while IK[k] != 0 {
        if IK[k] == key { return k }
        k = (k + 1) & 511;
    };
    -1
}

/** Empty the image atlas when it overflowed; true when that happened. */
def image_reset() -> bool {
    if !ifull { return false }
    generation++;
    ifull = false;
    images = 0;
    ix = 0;
    iy = 0;
    ih = 0;
    image_clean();
    // A different picture can now occupy the very same quad and texels.
    soft_forget();
    for i in 0..512 { IK[i] = 0 }
    true
}

/** Scale sw x sh straight-alpha R G B A pixels at `src` to w x h texels, by area
average or bilinear, whichever the direction needs: a slot, or -1 (no room). */
def image_put(key: long, src: long, sw: long, sh: long, w: long, h: long) -> long {
    if w < 1 || h < 1 || sw < 1 || sh < 1 || w > IMAGES || h > IMAGES { return -1 }
    if ix + w > IMAGES { iy += ih; ix = 0; ih = 0; }
    if iy + h > IMAGES || images > 380 { ifull = true; return -1 }
    if (iy + h) * IMAGES * 4 > len(IMG) {
        let rows = 16;
        while rows < iy + h { rows *= 2; }
        mem.room(IMG, rows * IMAGES * 4);
    }
    let out = mem.addr(IMG);
    let sx = (sw << 16) / w;
    let sy = (sh << 16) / h;
    for y in 0..h {
        let q: *byte = ptr_from(out + ((iy + y) * IMAGES + ix) * 4);
        if sw == w && sh == h {
            let p: *u32 = ptr_from(src + y * w * 4);
            let dest: *u32 = ptr_from(ptr_addr(q));
            for x in 0..w {
                let c = *p as long;
                let a = c >>> 24;
                if a != 255 {
                    c = (a << 24) | ((((c >> 16) & 255) * a / 255) << 16)
                        | ((((c >> 8) & 255) * a / 255) << 8) | ((c & 255) * a / 255);
                };
                *dest = c as u32;
                dest += 1;
                p += 1;
            }
            continue
        }
        let y0 = y * sy;
        let y1 = max(y0 + sy, y0 + 65536);
        if sy < 65536 { y0 = max(0, y0 + sy / 2 - 32768); y1 = y0 + 65536; }
        for x in 0..w {
            let x0 = x * sx;
            let x1 = max(x0 + sx, x0 + 65536);
            if sx < 65536 { x0 = max(0, x0 + sx / 2 - 32768); x1 = x0 + 65536; }
            let r = 0;
            let g = 0;
            let b = 0;
            let a = 0;
            let t = 0;
            let v = y0 >> 16;
            while v << 16 < y1 {
                let wy = min(y1, (v + 1) << 16) - max(y0, v << 16);
                let row = src + min(v, sh - 1) * sw * 4;
                let u = x0 >> 16;
                while u << 16 < x1 {
                    let wt = (wy * (min(x1, (u + 1) << 16) - max(x0, u << 16))) >> 16;
                    let p: *u32 = ptr_from(row + min(u, sw - 1) * 4);
                    let c = *p as long;
                    let al = (c >> 24) * wt;
                    r += (c & 255) * al;
                    g += ((c >> 8) & 255) * al;
                    b += ((c >> 16) & 255) * al;
                    a += al;
                    t += wt;
                    u++;
                }
                v++;
            }
            let d = max(t * 255, 1);
            *q = (r / d) as byte;
            q += 1;
            *q = (g / d) as byte;
            q += 1;
            *q = (b / d) as byte;
            q += 1;
            *q = (a / max(t, 1)) as byte;
            q += 1;
        }
    }
    iy0 = min(iy0, iy);
    iy1 = max(iy1, iy + h);
    let k = (key * 0x9e3779b97f4a7c1 >>> 24) & 511;
    while IK[k] != 0 { k = (k + 1) & 511 }
    IK[k] = key;
    IW[k] = ix | (iy << 12) | (w << 24) | (h << 36);
    images++;
    revision++;
    ix += w;
    ih = max(ih, h);
    k
}

// ------------------------------------------------------------------- pixels ----

let PIXELS: [byte] = [];                // B G R X, `tw` pixels a row
let tw = 0;
let th = 0;
let px = 0;                             // the address of PIXELS
let gx0 = 0;                            // the region being drawn, whole pixels
let gy0 = 0;
let gx1 = 0;
let gy1 = 0;

/** The canvas of the software renderer: call it before the first frame and after
a resize, between frames. */
def soft_size(w: long, h: long) -> void {
    let want = w * h * 4 + 8;
    mem.room(PIXELS, want);
    tw = w;
    th = h;
    px = ptr_addr(&PIXELS[0]);
    soft_forget();
}

/** The address of the pixels: 0xXXRRGGBB words, rows top to bottom. */
def soft_pixels() -> long { px }

// `c` (0xRRGGBB) over a pixel at coverage a, 0..256
def over_px(q: *u32, c: long, a: long) -> void {
    let d = *q as long;
    let ia = 256 - a;
    *q = (((((d & 0xff00ff) * ia + (c & 0xff00ff) * a) >> 8) & 0xff00ff)
        | ((((d & 0xff00) * ia + (c & 0xff00) * a) >> 8) & 0xff00)) as u32;
}

def span(x0: long, x1: long, y: long, c: long, a: long) -> void {
    let l = max(x0, gx0);
    let r = min(x1, gx1);
    if l >= r || a <= 0 { return; }
    let q: *u32 = ptr_from(px + (y * tw + l) * 4);
    let k = r - l;
    if a >= 256 {
        if l & 1 != 0 { *q = c as u32; q += 1; k--; }
        let w: *long = ptr_from(ptr_addr(q));
        let v = c | (c << 32);
        while k >= 2 { *w = v; w += 1; k -= 2; }
        if k > 0 { q = ptr_from(ptr_addr(w)); *q = c as u32; }
        return;
    }
    let rb = (c & 0xff00ff) * a;
    let g = (c & 0xff00) * a;
    let ia = 256 - a;
    while k > 0 {
        let d = *q as long;
        *q = (((((d & 0xff00ff) * ia + rb) >> 8) & 0xff00ff) | ((((d & 0xff00) * ia + g) >> 8) & 0xff00)) as u32;
        q += 1;
        k--;
    }
}

// R G B A bytes to 0xRRGGBB, and the alpha to 0..256
def rgb(c: long) -> long { ((c & 255) << 16) | (c & 0xff00) | ((c >> 16) & 255) }
def alpha(c: long) -> long { let a = (c >> 24) & 255; a + (a >> 7) }

def lerp(a: long, b: long, t: long) -> long {
    // two packed colours, t 0..256
    let it = 256 - t;
    return ((((a & 0xff00ff) * it + (b & 0xff00ff) * t) >> 8) & 0xff00ff)
    | (((((a >> 8) & 0xff00ff) * it + ((b >> 8) & 0xff00ff) * t)) & 0xff00ff00)
}

// The colour of a gradient t/65536 of the way: rounded per channel, as a GPU does it.
def slide(a: long, b: long, t: long) -> long {
    let it = 65536 - t;
    let p = (((a & 255) | ((a & 0xff0000) << 16)) * it + ((b & 255) | ((b & 0xff0000) << 16)) * t + 0x800000008000) >>> 16;
    let q = ((((a >> 8) & 255) | ((a & 0xff000000) << 8)) * it + (((b >> 8) & 255) | ((b & 0xff000000) << 8)) * t + 0x800000008000) >>> 16;
    (p & 255) | ((q & 255) << 8) | (((p >>> 32) & 255) << 16) | (((q >>> 32) & 255) << 24)
}

def fabs(x: float) -> float { x < 0.0 ? -x : x }
def fmin(a: float, b: float) -> float { a < b ? a : b }
def fmax(a: float, b: float) -> float { a > b ? a : b }
def cover(d: float) -> long {
    // distance to an edge in pixels (inside is negative) -> 0..256
    d <= -0.5 ? 256 : d >= 0.5 ? 0 : ((0.5 - d) * 256.0) as long
}

// Signed distance from (x, y), relative to the centre, to a rounded box.
def round_box(x: float, y: float, hw: float, hh: float, r: float) -> float {
    let qx = fabs(x) - hw + r;
    let qy = fabs(y) - hh + r;
    if qx <= 0.0 { return fmax(qx, qy) - r }
    if qy <= 0.0 { return qx - r }
    math.sqrt(qx * qx + qy * qy) - r
}

def shade_rect(q: Quad) -> void {
    let x0 = q.x >> 6;
    let y0 = q.y >> 6;
    let x1 = (q.x + q.w + 63) >> 6;
    let y1 = (q.y + q.h + 63) >> 6;
    let c0 = q.c0 as long;
    let c1 = q.c1 as long;
    let bw = q.bw as long;
    let flat = c0 == c1;
    let across = q.p1 != 0;
    let hw = (q.w as float) / 128.0;
    let hh = (q.h as float) / 128.0;
    let mx = (q.x as float) / 64.0 + hw;
    let my = (q.y as float) / 64.0 + hh;
    let whole = (q.x | q.y | q.w | q.h | bw) & 63 == 0;
    let b = bw >> 6;
    let bc = q.bc as long;
    let bca = alpha(bc);
    let bcc = rgb(bc);
    if flat && whole && (q.r0 | q.r1 | q.r2 | q.r3) == 0 {
        let colour = rgb(c0);
        let a = alpha(c0);
        let left = min(x0 + b, x1);
        let right = max(left, x1 - b);
        for y in max(y0, gy0)..min(y1, gy1) {
            if y < y0 + b || y >= y1 - b { span(x0, x1, y, bcc, bca); }
            else {
                if b > 0 { span(x0, left, y, bcc, bca); span(right, x1, y, bcc, bca); }
                if a != 0 { span(left, right, y, colour, a); }
            }
        }
        return;
    }
    let fb = (bw as float) / 64.0;
    for y in max(y0, gy0)..min(y1, gy1) {
        let py = (y as float) + 0.5 - my;
        // how far in from each side this row needs a distance per pixel
        let rl = (py < 0.0 ? q.r0 : q.r3) as long;
        let rr = (py < 0.0 ? q.r1 : q.r2) as long;
        let edge = (hh - fabs(py)) * 64.0;
        let zl = edge < (rl as float) ? (rl + 63) >> 6 : 0;
        let zr = edge < (rr as float) ? (rr + 63) >> 6 : 0;
        if !whole { zl = x1 - x0; zr = 0; }
        let row = c0;
        if !flat && !across { row = slide(c0, c1, clamp(((y - y0) * 131072 + 65536) / max(2 * (y1 - y0), 1), 0, 65536)); }
        let mid_l = min(x0 + zl, x1);
        let mid_r = max(x1 - zr, mid_l);
        // the plain middle of the row
        if mid_l < mid_r {
            if b > 0 && (y < y0 + b || y >= y1 - b) { span(mid_l, mid_r, y, bcc, bca); }
            else {
                let il = max(mid_l, x0 + b);
                let ir = min(mid_r, x1 - b);
                if b > 0 {
                    if mid_l < il { span(mid_l, il, y, bcc, bca); }
                    if ir < mid_r { span(ir, mid_r, y, bcc, bca); }
                }
                if flat || !across { span(il, ir, y, rgb(row), alpha(row)); }
                else {
                    for x in max(il, gx0)..min(ir, gx1) {
                        let c = slide(c0, c1, clamp(((x - x0) * 131072 + 65536) / max(2 * (x1 - x0), 1), 0, 65536));
                        over_px(ptr_from(px + (y * tw + x) * 4), rgb(c), alpha(c));
                    }
                }
            }
        }
        // the corners
        for side in 0..2 {
            let l = side == 0 ? x0 : mid_r;
            let r = side == 0 ? mid_l : x1;
            for x in max(l, gx0)..min(r, gx1) {
                let ax = (x as float) + 0.5 - mx;
                let rad = (ax < 0.0 ? rl : rr);
                let d = round_box(ax, py, hw, hh, (rad as float) / 64.0);
                let o = cover(d);
                if o > 0 {
                    let c = row;
                    if !flat && across { c = slide(c0, c1, clamp(((x - x0) * 131072 + 65536) / max(2 * (x1 - x0), 1), 0, 65536)); }
                    let p: *u32 = ptr_from(px + (y * tw + x) * 4);
                    if bw > 0 {
                        let i = cover(d + fb);
                        // fill inside, border between the two edges: they share the pixel
                        let af = (alpha(c) * i) >> 8;
                        let sum = af + ((bca * (o - i)) >> 8);
                        if sum > 0 { over_px(p, lerp(bcc, rgb(c), (af << 8) / sum), min(sum, 256)); }
                    } else { over_px(p, rgb(c), (alpha(c) * o) >> 8); }
                }
            }
        }
    }
}

def shade_shadow(q: Quad) -> void {
    let e = (q.p0 as float) / 64.0;
    let pad = (q.p0 + 63) >> 6;
    let x0 = (q.x >> 6) - pad;
    let y0 = (q.y >> 6) - pad;
    let x1 = ((q.x + q.w + 63) >> 6) + pad;
    let y1 = ((q.y + q.h + 63) >> 6) + pad;
    let hw = (q.w as float) / 128.0;
    let hh = (q.h as float) / 128.0;
    let mx = (q.x as float) / 64.0 + hw;
    let my = (q.y as float) / 64.0 + hh;
    let r = fmin((q.r0 as float) / 64.0 + 0.5 * e, fmin(hw, hh));
    let c = rgb(q.c0 as long);
    let a = alpha(q.c0 as long);
    // p1: an opaque box covers everything `p1` px inside the shape; skip it there
    let skip = q.p1 as long;
    let sx0 = q.u as long;
    let sy0 = q.v as long;
    let sx1 = sx0 + q.uw as long;
    let sy1 = sy0 + q.uh as long;
    for y in max(y0, gy0)..min(y1, gy1) {
        let py = (y as float) + 0.5 - my;
        let inside = skip != 0 && y >= sy0 && y < sy1;
        let x = max(x0, gx0);
        let xe = min(x1, gx1);
        let p: *u32 = ptr_from(px + (y * tw + x) * 4);
        while x < xe {
            if inside && x >= sx0 && x < sx1 { p += min(sx1, xe) - x; x = min(sx1, xe); }
            else {
                let d = round_box((x as float) + 0.5 - mx, py, hw, hh, r);
                if d < e {
                    let t = d <= -e ? 0.0 : (d + e) / (2.0 * e);
                    let s = 1.0 - t * t * (3.0 - 2.0 * t);
                    over_px(p, c, ((s * s * 256.0) as long * a) >> 8);
                }
                p += 1;
                x++;
            }
        }
    }
}

def shade_glyph(q: Quad, atlas: long, stride: long) -> void {
    let x0 = q.x >> 6;
    let y0 = q.y >> 6;
    let c = rgb(q.c0 as long);
    let a = alpha(q.c0 as long);
    let l = max(x0, gx0);
    let r = min(x0 + q.uw as long, gx1);
    let rb = c & 0xff00ff;
    let g = c & 0xff00;
    for y in max(y0, gy0)..min(y0 + q.uh as long, gy1) {
        let s: *byte = ptr_from(atlas + (q.v + y - y0) * stride + q.u + l - x0);
        let p: *u32 = ptr_from(px + (y * tw + l) * 4);
        let k = r - l;
        while k > 0 {
            let m = *s as long;
            if m != 0 {
                let t = ((m + (m >> 7)) * a) >> 8;
                let d = *p as long;
                let it = 256 - t;
                *p = (((((d & 0xff00ff) * it + rb * t) >> 8) & 0xff00ff) | ((((d & 0xff00) * it + g * t) >> 8) & 0xff00)) as u32;
            }
            s += 1;
            p += 1;
            k--;
        }
    }
}

def shade_image(q: Quad) -> void {
    let x0 = q.x >> 6;
    let y0 = q.y >> 6;
    let w = q.w >> 6;
    let h = q.h >> 6;
    if w < 1 || h < 1 { return; }
    let a = alpha(q.c0 as long);
    let hw = (w as float) * 0.5;
    let hh = (h as float) * 0.5;
    let rad = (q.r0 as float) / 64.0;
    let zone = (q.r0 + 63) >> 6;
    let src = ptr_addr(&IMG[0]);
    for y in max(y0, gy0)..min(y0 + h, gy1) {
        let v = q.v + (2 * (y - y0) + 1) * q.uh / (2 * h);
        let corner = y < y0 + zone || y >= y0 + h - zone;
        for x in max(x0, gx0)..min(x0 + w, gx1) {
            let s: *u32 = ptr_from(src + (v * IMAGES + q.u + (2 * (x - x0) + 1) * q.uw / (2 * w)) * 4);
            let c = *s as long;
            let o = a;
            if corner && (x < x0 + zone || x >= x0 + w - zone) {
                o = (o * cover(round_box(((x - x0) as float) + 0.5 - hw, ((y - y0) as float) + 0.5 - hh, hw, hh, rad))) >> 8;
            }
            // the texel is premultiplied: it is added, and hides 1 - its alpha of what is below
            let sa = (c >> 24) & 255;
            let ia = 65536 - ((sa * 257 + (sa >> 7)) * o >> 8);
            let so = o << 8;
            let p: *u32 = ptr_from(px + (y * tw + x) * 4);
            let d = *p as long;
            let sc = rgb(c);
            *p = ((((sc & 0xff0000) * so + (d & 0xff0000) * ia + 0x80000000) >> 16) & 0xff0000
                | (((sc & 0xff00) * so + (d & 0xff00) * ia + 0x800000) >> 16) & 0xff00
                | (((sc & 0xff) * so + (d & 0xff) * ia + 0x8000) >> 16) & 0xff) as u32;
        }
    }
}

def shade_line(q: Quad) -> void {
    let ax = (q.x as float) / 64.0;
    let ay = (q.y as float) / 64.0;
    let dx = (q.w as float) / 64.0;
    let dy = (q.h as float) / 64.0;
    let hw = (q.p0 as float) / 128.0;
    let l2 = dx * dx + dy * dy;
    let c = rgb(q.c0 as long);
    let a = alpha(q.c0 as long);
    let pad = hw + 1.0;
    let ty0 = (fmin(ay, ay + dy) - pad) as long;
    let ty1 = (fmax(ay, ay + dy) + pad) as long + 1;
    // half the horizontal extent of the band at one row
    let reach = pad * (l2 > 0.0 && fabs(dy) > 0.001 ? math.sqrt(l2) / fabs(dy) : 1.0e9);
    let lo = fmin(ax, ax + dx) - pad;
    let hi = fmax(ax, ax + dx) + pad;
    for y in max(ty0, gy0)..min(ty1, gy1) {
        let py = (y as float) + 0.5 - ay;
        let xl = lo;
        let xr = hi;
        if fabs(dy) > 0.001 {
            let xc = ax + dx * (py / dy);
            xl = fmax(lo, xc - reach);
            xr = fmin(hi, xc + reach);
        }
        for x in max(xl as long, gx0)..min(xr as long + 1, gx1) {
            let qx = (x as float) + 0.5 - ax;
            let t = l2 > 0.0 ? (qx * dx + py * dy) / l2 : 0.0;
            if t < 0.0 { t = 0.0; }
            if t > 1.0 { t = 1.0; }
            let ex = qx - dx * t;
            let ey = py - dy * t;
            let o = cover(math.sqrt(ex * ex + ey * ey) - hw);
            if o > 0 { over_px(ptr_from(px + (y * tw + x) * 4), c, (a * o) >> 8); }
        }
    }
}

const TAU = 6.283185307179586;

def shade_arc(q: Quad) -> void {
    let hw = (q.w as float) / 128.0;
    let mx = (q.x as float) / 64.0 + hw;
    let my = (q.y as float) / 64.0 + hw;
    let t = (q.p0 as float) / 64.0;
    let mid = hw - t * 0.5;
    let start = ((q.p1 & 0xffff) as float) / 65536.0;
    let sweep = (((q.p1 >> 16) & 0xffff) as float) / 65536.0;
    let whole = (q.p1 >> 16) & 0xffff == 0xffff;
    let flat = q.bw != 0;
    let c = rgb(q.c0 as long);
    let a = alpha(q.c0 as long);
    let s0x = math.sin(start * TAU);
    let s0y = -math.cos(start * TAU);
    let s1x = math.sin((start + sweep) * TAU);
    let s1y = -math.cos((start + sweep) * TAU);
    for y in max(q.y >> 6, gy0)..min((q.y + q.h + 63) >> 6, gy1) {
        let py = (y as float) + 0.5 - my;
        for x in max(q.x >> 6, gx0)..min((q.x + q.w + 63) >> 6, gx1) {
            let ax = (x as float) + 0.5 - mx;
            let l = math.sqrt(ax * ax + py * py);
            let o = cover(fabs(l - mid) - t * 0.5);
            if o > 0 && !whole {
                // signed distances to the two end rays, positive outside the sweep
                let e0 = ax * s0y - py * s0x;
                let e1 = py * s1x - ax * s1y;
                let d = sweep <= 0.5 ? fmax(e0, e1) : fmin(e0, e1);
                if flat { o = (o * cover(d)) >> 8; }
                else if d > 0.0 {
                    let ux = ax - s0x * mid;
                    let uy = py - s0y * mid;
                    let vx = ax - s1x * mid;
                    let vy = py - s1y * mid;
                    o = cover(math.sqrt(fmin(ux * ux + uy * uy, vx * vx + vy * vy)) - t * 0.5);
                }
            }
            if o > 0 { over_px(ptr_from(px + (y * tw + x) * 4), c, (a * o) >> 8); }
        }
    }
}

def shade_area(q: Quad) -> void {
    let x0 = (q.x as float) / 64.0;
    let w = (q.w as float) / 64.0;
    let y0 = q.y >> 6;
    let y1 = (q.y + q.h) >> 6;
    let c0 = q.c0 as long;
    let c1 = q.c1 as long;
    let slope = ((q.p1 - q.p0) as float) / 64.0;
    let top = (q.p0 as float) / 64.0;
    let steep = math.sqrt(1.0 + slope * slope / (w * w));
    for x in max(q.x >> 6, gx0)..min((q.x + q.w + 32) >> 6, gx1) {
        let t = ((x as float) + 0.5 - x0) / w;
        let edge = (y0 as float) + top + slope * t;
        for y in max(edge as long - 1, max(y0, gy0))..min(y1, gy1) {
            let o = cover((edge - (y as float) - 0.5) / steep);
            if o > 0 {
                let c = slide(c0, c1, clamp(((y - y0) * 131072 + 65536) / max(2 * (y1 - y0), 1), 0, 65536));
                over_px(ptr_from(px + (y * tw + x) * 4), rgb(c), (alpha(c) * o) >> 8);
            }
        }
    }
}

// ------------------------------------------------------------------ damage ----

const TILE = 64;
let HASH: [long; 16384] = [0; 16384];   // tiles of this frame, then of the last
let cols = 0;
let rows = 0;
let DX0: [long; 256] = [0; 256];
let DY0: [long; 256] = [0; 256];
let DX1: [long; 256] = [0; 256];
let DY1: [long; 256] = [0; 256];
let damages = 0;

def damage_count() -> long { damages }
def damage_x0(i: long) -> long { DX0[i] }
def damage_y0(i: long) -> long { DY0[i] }
def damage_x1(i: long) -> long { DX1[i] }
def damage_y1(i: long) -> long { DY1[i] }

/** Redraw everything next time. */
def soft_forget() -> void { for i in 8192..16384 { HASH[i] = -1 } }

// The pixels a quad may touch, clip included, into gx0..gy1.
def extent(q: Quad) -> bool {
    let x0 = q.x as long;
    let y0 = q.y as long;
    let x1 = x0 + q.w;
    let y1 = y0 + q.h;
    let k = q.kind as long;
    if k == LINE {
        x0 = min(q.x, q.x + q.w);
        x1 = max(q.x, q.x + q.w);
        y0 = min(q.y, q.y + q.h);
        y1 = max(q.y, q.y + q.h);
    }
    if k == SHADOW || k == LINE {
        let e = q.p0 + 64;
        x0 -= e;
        y0 -= e;
        x1 += e;
        y1 += e;
    }
    gx0 = max(max(x0 >> 6, q.cx0 as long), 0);
    gy0 = max(max(y0 >> 6, q.cy0 as long), 0);
    gx1 = min(min((x1 + 63) >> 6, q.cx1 as long), tw);
    gy1 = min(min((y1 + 63) >> 6, q.cy1 as long), th);
    gx0 < gx1 && gy0 < gy1
}

def hash_tiles(seed: long) -> void {
    cols = min((tw + TILE - 1) / TILE, 128);
    rows = min((th + TILE - 1) / TILE, 64);
    for i in 0..cols * rows { HASH[i] = seed }
    for i in 0..quads.n {
        let q = at(i);
        if extent(q) {
            let p: *long = ptr_from(ptr_addr(&quads.data[0]) + i * QUAD);
            let h = 0;
            for k in 0..8 { h = (h ^ *p) * 0x100000001b3; h = h ^ (h >>> 31); p += 1; }
            for r in gy0 / TILE..min((gy1 - 1) / TILE + 1, rows) {
                for c in gx0 / TILE..min((gx1 - 1) / TILE + 1, cols) {
                    let t = r * cols + c;
                    HASH[t] = (HASH[t] ^ h) * 0x100000001b3 + 1;
                }
            }
        }
    }
}

def draw_region(x0: long, y0: long, x1: long, y1: long, bg: long, atlas: long, stride: long) -> void {
    gx0 = x0;
    gy0 = y0;
    gx1 = x1;
    gy1 = y1;
    for y in y0..y1 { span(x0, x1, y, bg, 256) }
    for i in 0..quads.n {
        let q = at(i);
        if extent(q) {
            gx0 = max(gx0, x0);
            gy0 = max(gy0, y0);
            gx1 = min(gx1, x1);
            gy1 = min(gy1, y1);
            if gx0 < gx1 && gy0 < gy1 {
                let k = q.kind as long;
                if k == GLYPH { shade_glyph(q, atlas, stride); }
                else if k == RECT { shade_rect(q); }
                else if k == SHADOW { shade_shadow(q); }
                else if k == IMAGE { shade_image(q); }
                else if k == LINE { shade_line(q); }
                else if k == ARC { shade_arc(q); }
                else if k == AREA { shade_area(q); }
            }
        }
    }
}

// Software snapshot into a caller-owned BGRA buffer. Do not replace a window's
// back buffer or update its damage hashes.
def raster(dest: long, w: long, h: long, bg: long, atlas: long, stride: long) -> void {
    let old_px = px;
    let old_w = tw;
    let old_h = th;
    px = dest;
    tw = w;
    th = h;
    draw_region(0, 0, w, h, bg, atlas, stride);
    px = old_px;
    tw = old_w;
    th = old_h;
}

/** Draw the list. `bg` is 0xRRGGBB, `atlas` the glyph coverage, `epoch` changes
when the atlas is rebuilt. The rectangles that changed are damage_*(0..count). */
def soft_frame(bg: long, atlas: long, stride: long, epoch: long) -> void {
    hash_tiles(bg * 31 + epoch + 1);
    damages = 0;
    for r in 0..rows {
        let c = 0;
        while c < cols {
            if HASH[r * cols + c] == HASH[8192 + r * cols + c] { c++; }
            else {
                let from = c;
                while c < cols && HASH[r * cols + c] != HASH[8192 + r * cols + c] {
                    HASH[8192 + r * cols + c] = HASH[r * cols + c];
                    c++;
                }
                let x0 = from * TILE;
                let x1 = min(c * TILE, tw);
                let y1 = min((r + 1) * TILE, th);
                // extend a rectangle of the row above when it has the same columns
                let joined = false;
                for k in 0..damages {
                    if !joined && DX0[k] == x0 && DX1[k] == x1 && DY1[k] == r * TILE { DY1[k] = y1; joined = true }
                }
                if !joined {
                    let k = min(damages, 255);
                    if damages > 255 { DX0[k] = min(DX0[k], x0); DX1[k] = max(DX1[k], x1); DY1[k] = y1; }
                    else { DX0[k] = x0; DX1[k] = x1; DY0[k] = r * TILE; DY1[k] = y1; damages++; }
                }
            }
        }
    }
    for k in 0..damages { draw_region(DX0[k], DY0[k], DX1[k], DY1[k], bg, atlas, stride) }
}
