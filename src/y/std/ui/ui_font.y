// std/ui/ui_font.y -- text for ui: TrueType outlines to anti-aliased glyphs in one
// texture, and the metrics to lay them out.
//
// Sizes and positions are 26.6 fixed point in device pixels, so a layout is the
// same on every platform. A glyph is rasterised once per (face, size, quarter
// pixel, slant) by exact area coverage, and lives in an 8-bit atlas the renderers
// upload. Seven faces are built in (Inter in three weights, JetBrains Mono, Noto
// Serif, Nunito and Lucide icons); missing characters can fall back to system fonts.
//
// Storage is set up once per face; lookup and rasterisation do not allocate.
import std.math;
import ui_mem as mem;
import ui_face;
import std.syslib as dl;

export { host_draw, host_pixels, HOST_FACE, REGULAR, MONO, ICONS, ATLAS, FONT_MAX,
    init, medium, semibold, mono, serif, rounded, face_glyph, advance, kern, ascent, descent, slot,
    slot_x, slot_y, slot_w, slot_h, slot_dx, slot_dy, slot_ds,
    atlas_addr, atlas_dirty, atlas_clean, atlas_reset, atlas_generation, dirty_y0, dirty_y1, used_y1,
    atlas_revision, atlas_synced, atlas_rows,
    icon_code, mask_begin, mask_line, mask_end, set_system_glyph };

// The UI_FACE_ prefix opts these private embeds into ui_font_data.y's
// compact layout when compiled as std.ui. The ordinary sfnt works too.
embed UI_FACE_REGULAR from "assets/Inter-Regular.ttf";
embed UI_FACE_MEDIUM from "assets/Inter-Medium.ttf";
embed UI_FACE_SEMIBOLD from "assets/Inter-SemiBold.ttf";
embed UI_FACE_MONO_FALLBACK from "assets/Mono-Regular.ttf";
embed UI_FACE_MONO_MORE from "assets/Mono-Regular.ttf";
embed UI_FACE_SERIF from "assets/Serif-Bold.ttf";
embed UI_FACE_ROUNDED from "assets/Rounded-ExtraBold.ttf";
embed UI_FACE_ICONS from "assets/Lucide.ttf";
embed ICON_NAMES from "assets/icons.txt";

const REGULAR = 0;
const MEDIUM = 1;
const SEMIBOLD = 2;
const MONO = 3;
const ICONS = 4;
const SERIF = 6;                        // slot 5 is reserved for system fallback
const ROUNDED = 7;
const HOST_FACE = 8;                    // no tables; glyph = code point, drawn by the host
const FONT_MAX = 20480;                 // 320 px, the largest glyph rasterised (26.6)

/** The atlas is ATLAS x ATLAS bytes of coverage. */
const ATLAS = 1024;

// one entry per face: where its tables are, and its scale
let base: [long; 8] = [0; 8];
let glyf: [long; 8] = [0; 8];
let loca: [long; 8] = [0; 8];
let loca32: [long; 8] = [0; 8];
let compact: [bool; 8] = [false; 8];
let hmtx: [long; 8] = [0; 8];
let nhm: [long; 8] = [0; 8];
let ngl: [long; 8] = [0; 8];
let cmap: [long; 8] = [0; 8];
let kerns: [long; 8] = [0; 8];
let nkern: [long; 8] = [0; 8];
let upem: [long; 8] = [0; 8];
let asc: [long; 8] = [0; 8];
let desc: [long; 8] = [0; 8];
let quick: [long; 4096] = [-1; 4096];   // glyph of characters 0..511, per face

// ------------------------------------------------------------- reading a font ----

def be16(p: long) -> long { let q: *u16be = ptr_from(p); *q as long }
def bes16(p: long) -> long { let q: *i16be = ptr_from(p); *q as long }
def be32(p: long) -> long { let q: *u32be = ptr_from(p); *q as long }
def u8at(p: long) -> long { let q: *byte = ptr_from(p); *q as long }

// The bytes of a constant string, in place: a length word, then the text.
def data_of(s: str) -> long {
    let t = s;
    let q: *long = ptr_from(ptr_addr(&t));
    *q + 8
}

def table(font: long, tag: long) -> long {
    let n = be16(font + 4);
    for i in 0..n {
        let r = font + 12 + i * 16;
        if be32(r) == tag { return r }
    }
    0
}

def find_table(file: long, font: long, tag: long) -> long {
    let r = table(font, tag);
    r == 0 ? 0 : file + be32(r + 8)
}

// The best character map: 32-bit code points first, then the 16-bit one.
def pick_cmap(t: long) -> long {
    let n = be16(t + 2);
    let best = 0;
    for i in 0..n {
        let sub = t + be32(t + 4 + i * 8 + 4);
        let f = be16(sub);
        if f == 12 { return sub }
        if f == 4 { best = sub }
    }
    best
}

def add_face(f: long, file: long, at: long) -> bool {
    let font = file + at;
    let head = find_table(file, font, 0x68656164);
    let hhea = find_table(file, font, 0x68686561);
    let maxp = find_table(file, font, 0x6d617870);
    let cm = find_table(file, font, 0x636d6170);
    glyf[f] = find_table(file, font, 0x676c7966);
    if head == 0 || hhea == 0 || maxp == 0 || cm == 0 || glyf[f] == 0 { return false }
    loca[f] = find_table(file, font, 0x6c6f6361);
    hmtx[f] = find_table(file, font, 0x686d7478);
    loca32[f] = be16(head + 50);
    upem[f] = be16(head + 18);
    ngl[f] = be16(maxp + 4);
    asc[f] = bes16(hhea + 4);
    desc[f] = -bes16(hhea + 6);
    nhm[f] = be16(hhea + 34);
    cmap[f] = pick_cmap(cm);
    let k = find_table(file, font, 0x6b65726e);
    // Only private embeds have byte offsets and packed paths. YUI1 from
    // earlier compilers has class kerning but otherwise ordinary sfnt data.
    let magic = f == 5 ? 0 : be32(font);
    compact[f] = magic == 0x59554932;
    if k != 0 && (compact[f] || magic == 0x59554931) {
        nkern[f] = -be16(k);            // negative stride instead of a pair count
        kerns[f] = k;
    } else if k != 0 && be16(k) == 0 && be16(k + 2) > 0 && be16(k + 8) >> 8 == 0 {
        nkern[f] = be16(k + 10);
        kerns[f] = k + 18;
    }
    base[f] = font;
    cmap[f] != 0
}

def cmap_find(t: long, cp: long) -> long {
    if be16(t) == 12 {
        let lo = 0;
        let hi = be32(t + 12) - 1;
        while lo <= hi {
            let mid = (lo + hi) / 2;
            let g = t + 16 + mid * 12;
            if cp < be32(g) { hi = mid - 1 }
            else if cp > be32(g + 4) { lo = mid + 1 }
            else { return be32(g + 8) + cp - be32(g) }
        }
        return 0
    }
    if cp > 0xffff { return 0 }
    let segx2 = be16(t + 6);
    let lo = 0;
    let hi = segx2 / 2 - 1;
    while lo < hi {
        let mid = (lo + hi) / 2;
        if be16(t + 14 + mid * 2) < cp { lo = mid + 1 } else { hi = mid }
    }
    let end = t + 14 + lo * 2;
    let start = end + segx2 + 2;
    if be16(end) < cp || be16(start) > cp { return 0 }
    let delta = be16(start + segx2);
    let ro_at = start + segx2 * 2;
    let ro = be16(ro_at);
    if ro == 0 { return (cp + delta) & 0xffff }
    let g = be16(ro_at + ro + (cp - be16(start)) * 2);
    g == 0 ? 0 : (g + delta) & 0xffff
}

// ------------------------------------------------------------------ fallback ----

let sys_state = 0;                      // 0 not looked for, 1 found, -1 none
let sys_glyph = 0;                      // 1: the host draws the characters no face has (the web)

/** The web build lets the browser draw characters no built-in face has. */
def set_system_glyph(on: bool) -> void { sys_glyph = on ? 1 : 0; }

def try_system(path: str) -> bool {
    let file = dl.map_file(path);
    if file == 0 { return false }
    let at = be32(file) == 0x74746366 ? be32(file + 12) : 0;
    add_face(5, file, at)
}

def find_system() -> void {
    sys_state = -1;
    if try_system("/usr/share/fonts/google-droid-sans-fonts/DroidSansFallbackFull.ttf")
    || try_system("/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf")
    || try_system("/usr/share/fonts/wqy-microhei-fonts/wqy-microhei.ttc")
    || try_system("/usr/share/fonts/truetype/wqy/wqy-microhei.ttc")
    || try_system("/usr/share/fonts/wenquanyi/wqy-microhei/wqy-microhei.ttc")
    || try_system("/usr/share/fonts/TTF/DejaVuSans.ttf")
    || try_system("/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf")
    || try_system("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf") { sys_state = 1; }
}

// ------------------------------------------------------------------- lookups ----

let ICON_HASH: [long; 1024] = [0; 1024];

def hash_bytes(s: str, lo: long, hi: long) -> long {
    let h = 0x2545f491;
    for i in lo..hi { h = (h ^ s[i] as long) * 0x100000001b3 };
    (h ^ (h >>> 29)) & 0x7fffffffffff
}

// Keep the backing arrays alive alongside the table pointers. A selector
// may first run inside a transient description region.
let faces: [[byte]] = [b"", b"", b"", b"", b"", b"", b"", b""];

def add_builtin(f: long, data: str) -> void {
    let file = data_of(data);
    if be32(file) == 0x59554933 {
        let face = faces[f];
        ui_face.unpack(data, face);
        file = mem.addr(face);
    }
    add_face(f, file, 0);
}

// Regular and Mono are part of every string's fallback chain, including
// Canvas text. The other faces are only reachable through their selectors.
// Face tables live across atlas resets and are shared by all surfaces.
def init() -> void {
    if base[REGULAR] != 0 { return; }
    add_builtin(REGULAR, UI_FACE_REGULAR);
    add_builtin(MONO, UI_FACE_MONO_FALLBACK);
}

// The fallback already has the full cmap, metrics and glyph numbers.
// Fill in the remaining outlines once, in place, even if the atlas has
// cached fallback glyphs. Ordinary sfnt embeds already have every outline.
let mono_ready = false;
def mono() -> long {
    if !mono_ready {
        init();
        if be32(data_of(UI_FACE_MONO_MORE)) == 0x5955492b {
            ui_face.unpack(UI_FACE_MONO_MORE, faces[MONO]);
        }
        mono_ready = true;
    }
    MONO
}

def builtin(f: long, bytes: str) -> long {
    if base[f] == 0 { add_builtin(f, bytes); }
    f
}

def medium() -> long { builtin(MEDIUM, UI_FACE_MEDIUM) }
def semibold() -> long { builtin(SEMIBOLD, UI_FACE_SEMIBOLD) }
def serif() -> long { builtin(SERIF, UI_FACE_SERIF) }
def rounded() -> long { builtin(ROUNDED, UI_FACE_ROUNDED) }

def init_icons() -> void {
    add_builtin(ICONS, UI_FACE_ICONS);
    let from = 0;
    let n = 0;
    for i in 0..len(ICON_NAMES) {
        if ICON_NAMES[i] == '\n' {
            let h = hash_bytes(ICON_NAMES, from, i);
            let k = h & 1023;
            while ICON_HASH[k] != 0 { k = (k + 1) & 1023 }
            ICON_HASH[k] = (h << 12) | (n + 1);
            from = i + 1;
            n++;
        }
    }
}

/** The character of a Lucide icon by its name, or 0. */
def icon_code(name: str) -> long {
    if base[ICONS] == 0 { init_icons(); }
    let h = hash_bytes(name, 0, len(name));
    let k = h & 1023;
    while ICON_HASH[k] != 0 {
        if ICON_HASH[k] >>> 12 == (h << 12) >>> 12 { return 0xe000 + (ICON_HASH[k] & 0xfff) - 1 }
        k = (k + 1) & 1023;
    }
    0
}

def glyph_in(f: long, cp: long) -> long {
    if cp < 512 {
        let g = quick[f * 512 + cp];
        if g < 0 {
            g = cmap_find(cmap[f], cp);
            quick[f * 512 + cp] = g;
        }
        return g
    }
    cmap_find(cmap[f], cp)
}

/** The face and glyph that draw a character: face << 32 | glyph. */
def face_glyph(f: long, cp: long) -> long {
    let g = glyph_in(f, cp);
    if g != 0 { return (f << 32) | g }
    if f != REGULAR && f != ICONS {
        g = glyph_in(REGULAR, cp);
        if g != 0 { return g }
    }
    if f != MONO {
        g = glyph_in(MONO, cp);
        if g != 0 { return (MONO << 32) | g }
    }
    if sys_glyph != 0 { return (HOST_FACE << 32) | cp }
    if sys_state == 0 { find_system(); }
    if sys_state > 0 {
        g = glyph_in(5, cp);
        if g != 0 { return (5 << 32) | g }
    };
    glyph_in(REGULAR, 0xfffd)
}

/** Advance width at `size`, both 26.6. */
def advance(f: long, g: long, size: long) -> long {
    if f == HOST_FACE { return g >= 0x2e80 ? size : size * 5 / 8 }
    let i = g < nhm[f] ? g : nhm[f] - 1;
    let stride = compact[f] ? 2 : 4;
    (be16(hmtx[f] + i * stride) * size + upem[f] / 2) / upem[f]
}

// Cache font units, including missing pairs. Different sizes share the lookup.
let pairs: [long; 2048] = [0; 2048];

/** The kerning between two glyphs of one face at `size`, 26.6. */
def kern(f: long, a: long, b: long, size: long) -> long {
    if f == HOST_FACE { return 0 }
    let n = nkern[f];
    if n == 0 { return 0 }
    let t = kerns[f];
    if n < 0 {
        // Two class IDs select a cell; the cell indexes signed font units.
        let count = ngl[f];
        if a < 0 || a >= count || b < 0 || b >= count { return 0 }
        let row = u8at(t + 4 + a);
        let col = u8at(t + 4 + count + b);
        let cell = u8at(t + 4 + count * 2 + row * (-n) + col);
        return bes16(t + be16(t + 2) + cell * 2) * size / upem[f]
    }
    let key = (a << 16) | b;
    let tag = ((f + 1) << 32) | key;
    let i = (tag * 0x9e3779b97f4a7c1) >>> 53;
    let hit = pairs[i];
    if hit >>> 16 == tag { return (hit as i16) as long * size / upem[f] }
    let lo = 0;
    let hi = n - 1;
    while lo <= hi {
        let mid = (lo + hi) / 2;
        let k = be32(t + mid * 6);
        if k == key {
            let v = bes16(t + mid * 6 + 4);
            pairs[i] = (tag << 16) | (v & 0xffff);
            return v * size / upem[f]
        }
        if k < key { lo = mid + 1 } else { hi = mid - 1 }
    }
    pairs[i] = tag << 16;
    0
}

def ascent(f: long, size: long) -> long { f == HOST_FACE ? size * 7 / 8 : asc[f] * size / upem[f] }
def descent(f: long, size: long) -> long { f == HOST_FACE ? size / 4 : desc[f] * size / upem[f] }

// ---------------------------------------------------------------- rasteriser ----
//
// Signed area accumulation: every edge adds, to each pixel it crosses, how much
// of the pixel to its right changes sides; one running sum along a row then gives
// exact coverage. A path is a set of closed loops in pixels, y down.

let PIX: [byte] = [];
PIX = mem.zeros(ATLAS * ATLAS);
const SLOTS = 8192;                     // a power of two
let KEYS: [long; 8192] = [0; 8192];
let WHERE: [long; 8192] = [0; 8192];    // x | y << 12 | w << 24 | h << 36
let SHIFT: [long; 8192] = [0; 8192];    // (dx + 2^20) | (dy + 2^20) << 24 | shrink << 48
let used = 0;
let shelf_y = 0;
let shelf_h = 0;
let shelf_x = 0;
let dy0 = ATLAS;
let dy1 = 0;
let generation = 0;
let full = false;
def used_y1() -> long { shelf_y + shelf_h }

const MASK_MAX = 420;                   // the largest mask side
let ACC: [byte] = [];
let mw = 0;
let mh = 0;

/** Start a mask of w x h pixels (clipped to 420 x 420). */
def mask_begin(w: long, h: long) -> void {
    mw = clamp(w, 1, MASK_MAX);
    mh = clamp(h, 1, MASK_MAX);
    let n = (mw + 2) * mh;
    mem.room(ACC, n * 8);
    let q: *long = ptr_from(mem.addr(ACC));
    while n > 0 { *q = 0; q += 1; n--; }
}

def acc(row: *float, x: long, v: float) -> void {
    let i = x < 0 ? 0 : x > mw ? mw + 1 : x;
    let q = row + i;
    *q = *q + v;
}

def fmin(a: float, b: float) -> float { a < b ? a : b }
def fmax(a: float, b: float) -> float { a > b ? a : b }

/** One directed edge, in pixels. */
def mask_line(x0: float, y0: float, x1: float, y1: float) -> void {
    if y0 == y1 { return; }
    let dir = 1.0;
    let ax = x0;
    let ay = y0;
    let bx = x1;
    let by = y1;
    if y0 > y1 { dir = -1.0; ax = x1; ay = y1; bx = x0; by = y0; }
    let dxdy = (bx - ax) / (by - ay);
    let x = ax;
    if ay < 0.0 { x -= ay * dxdy; ay = 0.0; }
    let y = ay as long;
    let rows: *float = ptr_from(ptr_addr(&ACC[0]));
    while y < mh && (y as float) < by {
        let row = rows + y * (mw + 2);
        let top = y as float;
        let dy = fmin(top + 1.0, by) - fmax(top, ay);
        let xn = x + dxdy * dy;
        let d = dy * dir;
        let l = fmin(x, xn);
        let r = fmax(x, xn);
        if r <= 0.0 { acc(row, 0, d); }
        else if l < (mw as float) {
            if l < 0.0 { l = 0.0; }
            let li = l as long;
            let lf = li as float;
            let ri = r as long;
            if (ri as float) < r { ri++; }
            if ri <= li + 1 {
                let mid = 0.5 * (l + r) - lf;
                acc(row, li, d - d * mid);
                acc(row, li + 1, d * mid);
            } else {
                let s = 1.0 / (r - l);
                let f0 = l - lf;
                let a0 = 0.5 * s * (1.0 - f0) * (1.0 - f0);
                let f1 = r - (ri as float) + 1.0;
                let am = 0.5 * s * f1 * f1;
                acc(row, li, d * a0);
                if ri == li + 2 { acc(row, li + 1, d * (1.0 - a0 - am)); }
                else {
                    let a1 = s * (1.5 - f0);
                    acc(row, li + 1, d * (a1 - a0));
                    let k = li + 2;
                    while k < ri - 1 { acc(row, k, d * s); k++; }
                    let a2 = a1 + ((ri - li - 3) as float) * s;
                    acc(row, ri - 1, d * (1.0 - a2 - am));
                }
                acc(row, ri, d * am);
            }
        }
        x = xn;
        y++;
    }
}

def mask_quad(x0: float, y0: float, cx: float, cy: float, x1: float, y1: float) -> void {
    let ddx = x0 - 2.0 * cx + x1;
    let ddy = y0 - 2.0 * cy + y1;
    let n = (math.sqrt(math.sqrt(ddx * ddx + ddy * ddy) * 2.5) as long) + 1;
    if n > 24 { n = 24 }
    let px = x0;
    let py = y0;
    for i in 1..n + 1 {
        let t = (i as float) / (n as float);
        let u = 1.0 - t;
        let qx = u * u * x0 + 2.0 * u * t * cx + t * t * x1;
        let qy = u * u * y0 + 2.0 * u * t * cy + t * t * y1;
        mask_line(px, py, qx, qy);
        px = qx;
        py = qy;
    }
}

/** Resolve the mask into the atlas: an atlas slot, or -1 when it is full. */
def mask_end(dx: long, dy: long, key: long) -> long {
    let s = place(mw, mh);
    if s < 0 { return -1 }
    let rows: *float = ptr_from(ptr_addr(&ACC[0]));
    let out = ptr_addr(&PIX[0]);
    for y in 0..mh {
        let q = rows + y * (mw + 2);
        let o: *byte = ptr_from(out + ((s >> 12) + y) * ATLAS + (s & 4095));
        let sum = 0.0;
        for x in 0..mw {
            sum += *q;
            let v = sum < 0.0 ? -sum : sum;
            *o = (v >= 1.0 ? 255 : (v * 255.0 + 0.5) as long) as byte;
            q += 1;
            o += 1;
        }
    }
    remember(key, s & 4095, s >> 12, mw, mh, dx, dy)
}

// ------------------------------------------------------------------ outlines ----

let PX: [float; 2048] = [0.0; 2048];
let PY: [float; 2048] = [0.0; 2048];
let ON: [long; 2048] = [0; 2048];

def glyph_addr(f: long, g: long) -> long {
    if g < 0 || g >= ngl[f] { return 0 }
    let a = 0;
    let b = 0;
    if loca32[f] != 0 {
        a = be32(loca[f] + g * 4);
        b = be32(loca[f] + g * 4 + 4);
    } else {
        let unit = compact[f] ? 1 : 2;
        a = be16(loca[f] + g * 2) * unit;
        b = be16(loca[f] + g * 2 + 2) * unit;
    }
    a == b ? 0 : glyf[f] + a
}

// YUI2 simple paths: a point count per contour, then signed deltas with
// the on-curve flag in bit 0 (see ui_font_data.y). A shared tail returns
// at contour end. Coordinates accumulate across contours just as in sfnt.
def trace_paths(fc: long, q: long, nc: long, a: float, b: float, c: float, d: float, e: float, f: float) -> void {
    let x = 0;
    let y = 0;
    for k in 0..nc {
        let n = u8at(q);
        q++;
        let resume = 0;
        for i in 0..n {
            let w = be16(q);
            if w >= 0xff00 {
                resume = q + 3;
                q = glyf[fc] + be16(q + 1);
                w = be16(q);
            }
            if w < 0x8000 {
                x += (w >> 8) - 64;
                y += ((w >> 1) & 127) - 64;
                q += 2;
            } else if w < 0xc000 {
                let v = ((w >> 2) & 4095) - 2048;
                if w & 2 != 0 { y += v; } else { x += v; }
                q += 2;
            } else if w < 0xe000 {
                w = (w << 8) | u8at(q + 2);
                x += ((w >> 11) & 1023) - 512;
                y += ((w >> 1) & 1023) - 512;
                q += 3;
            } else {
                w = be32(q);
                x += ((w >> 15) & 8191) - 4096;
                y += ((w >> 1) & 16383) - 8192;
                q += 4;
            }
            ON[i] = w;
            PX[i] = a * (x as float) + c * (y as float) + e;
            PY[i] = b * (x as float) + d * (y as float) + f;
        }
        if resume != 0 { q = resume; }
        if n >= 2 { loop_of(0, n - 1); }
    }
}

// Trace glyph `g` through the matrix (a b / c d) and offset (e f), in pixels.
def trace(fc: long, g: long, a: float, b: float, c: float, d: float, e: float, f: float, depth: long) -> void {
    let p = glyph_addr(fc, g);
    if p == 0 || depth > 5 { return; }
    let nc = bes16(p);
    if nc < 0 {
        let q = p + 10;
        let more = true;
        while more {
            let fl = be16(q);
            let sub = be16(q + 2);
            q += 4;
            let ox = 0.0;
            let oy = 0.0;
            if fl & 1 != 0 {
                if fl & 2 != 0 { ox = bes16(q) as float; oy = bes16(q + 2) as float; }
                q += 4;
            } else {
                if fl & 2 != 0 { ox = (u8at(q) as i8) as float; oy = (u8at(q + 1) as i8) as float; }
                q += 2;
            }
            let ma = 1.0;
            let mb = 0.0;
            let mc = 0.0;
            let md = 1.0;
            if fl & 8 != 0 { ma = (bes16(q) as float) / 16384.0; md = ma; q += 2; }
            else if fl & 0x40 != 0 {
                ma = (bes16(q) as float) / 16384.0;
                md = (bes16(q + 2) as float) / 16384.0;
                q += 4;
            } else if fl & 0x80 != 0 {
                ma = (bes16(q) as float) / 16384.0;
                mb = (bes16(q + 2) as float) / 16384.0;
                mc = (bes16(q + 4) as float) / 16384.0;
                md = (bes16(q + 6) as float) / 16384.0;
                q += 8;
            }
            self(fc, sub, a * ma + c * mb, b * ma + d * mb, a * mc + c * md, b * mc + d * md,
                a * ox + c * oy + e, b * ox + d * oy + f, depth + 1);
            more = fl & 0x20 != 0;
        }
        return;
    }
    if compact[fc] {
        trace_paths(fc, p + 10, nc, a, b, c, d, e, f);
        return;
    }
    let ends = p + 10;
    let n = be16(ends + (nc - 1) * 2) + 1;
    if n > 2048 { return; }
    let q = ends + nc * 2;
    q += 2 + be16(q);
    let i = 0;
    while i < n {
        let fl = u8at(q);
        q++;
        ON[i] = fl;
        i++;
        if fl & 8 != 0 {
            let r = u8at(q);
            q++;
            while r > 0 && i < n { ON[i] = fl; i++; r--; }
        }
    }
    let v = 0;
    for k in 0..n {
        let fl = ON[k];
        if fl & 2 != 0 { v += fl & 16 != 0 ? u8at(q) : -u8at(q); q++; }
        else if fl & 16 == 0 { v += bes16(q); q += 2; }
        PX[k] = v as float;
    }
    v = 0;
    for k in 0..n {
        let fl = ON[k];
        if fl & 4 != 0 { v += fl & 32 != 0 ? u8at(q) : -u8at(q); q++; }
        else if fl & 32 == 0 { v += bes16(q); q += 2; }
        let x = PX[k];
        let y = v as float;
        PX[k] = a * x + c * y + e;
        PY[k] = b * x + d * y + f;
    }
    let from = 0;
    for k in 0..nc {
        let to = be16(ends + k * 2);
        if to - from >= 1 { loop_of(from, to); }
        from = to + 1;
    }
}

// One closed contour of on- and off-curve points.
def loop_of(from: long, to: long) -> void {
    let sx = PX[from];
    let sy = PY[from];
    let i = from;
    if ON[from] & 1 == 0 {
        if ON[to] & 1 != 0 { sx = PX[to]; sy = PY[to]; }
        else { sx = 0.5 * (sx + PX[to]); sy = 0.5 * (sy + PY[to]); }
    } else { i++; }
    let x = sx;
    let y = sy;
    let cx = 0.0;
    let cy = 0.0;
    let ctl = false;
    while i <= to {
        let px = PX[i];
        let py = PY[i];
        if ON[i] & 1 != 0 {
            if ctl { mask_quad(x, y, cx, cy, px, py); } else { mask_line(x, y, px, py); }
            x = px;
            y = py;
            ctl = false;
        } else {
            if ctl {
                let hx = 0.5 * (cx + px);
                let hy = 0.5 * (cy + py);
                mask_quad(x, y, cx, cy, hx, hy);
                x = hx;
                y = hy;
            }
            cx = px;
            cy = py;
            ctl = true;
        }
        i++;
    }
    if ctl { mask_quad(x, y, cx, cy, sx, sy); } else { mask_line(x, y, sx, sy); }
}

// -------------------------------------------------------------------- atlas ----

def atlas_addr() -> long { ptr_addr(&PIX[0]) }
def atlas_rows(first: long, end: long) -> [byte] { PIX[first * ATLAS:end * ATLAS] }
/** True when texels changed since `atlas_clean`; rows dirty_y0()..dirty_y1(). */
def atlas_dirty() -> bool { dy0 < dy1 }
def dirty_y0() -> long { dy0 }
def dirty_y1() -> long { dy1 }
let revision = 0;
let synced = 0;
def atlas_revision() -> long { revision }
def atlas_synced() -> long { synced }
def atlas_clean() -> void { dy0 = ATLAS; dy1 = 0; synced = revision; }
/** Counts resets: a slot from an older generation is gone. */
def atlas_generation() -> long { generation }

/** Empty the atlas when it overflowed; true when that happened. Call it between
frames, never while slots are in use. */
def atlas_reset() -> bool {
    if !full { return false }
    full = false;
    used = 0;
    shelf_x = 0;
    shelf_y = 0;
    shelf_h = 0;
    generation++;
    for i in 0..SLOTS { KEYS[i] = 0 }
    true
}

// Room for w x h texels and a one-texel gutter: x | y << 12, or -1.
def place(w: long, h: long) -> long {
    if shelf_x + w + 1 > ATLAS {
        shelf_y += shelf_h;
        shelf_x = 0;
        shelf_h = 0;
    }
    if shelf_y + h + 1 > ATLAS || used * 4 > SLOTS * 3 { full = true; return -1 }
    let at = shelf_x | (shelf_y << 12);
    shelf_x += w + 1;
    shelf_h = max(shelf_h, h + 1);
    // clear the gutter: an earlier generation may have drawn there
    let out = ptr_addr(&PIX[0]);
    for y in shelf_y..shelf_y + h + 1 {
        let q: *byte = ptr_from(out + y * ATLAS + (at & 4095));
        let n = min(w + 1, ATLAS - (at & 4095));
        while n > 0 { *q = 0 as byte; q += 1; n--; }
    }
    revision++;
    dy0 = min(dy0, shelf_y);
    dy1 = max(dy1, shelf_y + h + 1);
    at
}

def remember(key: long, x: long, y: long, w: long, h: long, dx: long, dy: long) -> long {
    let k = (key * 0x9e3779b97f4a7c1 >>> 20) & (SLOTS - 1);
    while KEYS[k] != 0 { k = (k + 1) & (SLOTS - 1) }
    KEYS[k] = key;
    WHERE[k] = x | (y << 12) | (w << 24) | (h << 36);
    SHIFT[k] = (dx + 0x100000) | ((dy + 0x100000) << 24);
    used++;
    k
}

def slot_x(s: long) -> long { WHERE[s] & 4095 }
def slot_y(s: long) -> long { (WHERE[s] >> 12) & 4095 }
def slot_w(s: long) -> long { (WHERE[s] >> 24) & 4095 }
def slot_h(s: long) -> long { (WHERE[s] >> 36) & 4095 }
/** Pixels from the pen (rounded down) and the baseline to the mask's corner. */
def slot_dx(s: long) -> long { (SHIFT[s] & 0xffffff) - 0x100000 }
def slot_dy(s: long) -> long { ((SHIFT[s] >> 24) & 0xffffff) - 0x100000 }
/** How many times larger than its mask the glyph is drawn (1 but for huge text). */
def slot_ds(s: long) -> long { 1 }

def floor_of(x: float) -> long { let i = x as long; (i as float) > x ? i - 1 : i }

/** The atlas slot of a glyph at `size` (26.6 px), `sub` quarter pixels right of
the pixel grid, slanted when `italic`; -1 when it has no ink or no room. */
def slot(f: long, g: long, size: long, sub: long, italic: bool) -> long {
    // Four face bits, then 21 for a Unicode scalar on the host path.
    let key = 1 | (f << 1) | (g << 5) | (size << 26) | (sub << 42) | ((italic ? 1 : 0) << 45);
    let k = (key * 0x9e3779b97f4a7c1 >>> 20) & (SLOTS - 1);
    while KEYS[k] != 0 {
        if KEYS[k] == key { return WHERE[k] >> 24 == 0 ? -1 : k }
        k = (k + 1) & (SLOTS - 1);
    }
    if full { return -1 }
    if f == HOST_FACE { return host_slot(g, size, key) }
    let p = glyph_addr(f, g);
    if p == 0 {
        remember(key, 0, 0, 0, 0, 0, 0);
        return -1
    }
    let s = (size as float) / (64.0 * (upem[f] as float));
    let skew = italic ? 0.2 : 0.0;
    let ox = (sub as float) * 0.25;
    let xa = (bes16(p + 2) as float) * s;
    let ya = (bes16(p + 4) as float) * s;
    let xb = (bes16(p + 6) as float) * s;
    let yb = (bes16(p + 8) as float) * s;
    let x0 = floor_of(xa + ox + fmin(ya * skew, yb * skew));
    let x1 = floor_of(xb + ox + fmax(ya * skew, yb * skew)) + 1;
    let y0 = floor_of(-yb);
    let y1 = floor_of(-ya) + 1;
    mask_begin(x1 - x0 + 1, y1 - y0 + 1);
    trace(f, g, s, 0.0, s * skew, -s, ox - (x0 as float), -(y0 as float), 0);
    mask_end(x0, y0, key)
}

// A browser has every script and we have two alphabets: it rasterises the characters
// we have no outline for, into HOST, and their coverage goes in the atlas like any other.
const HOST_ROOM = 131072;
let HOST: [byte] = [];
if dl.web() || dl.macos() { HOST = mem.zeros(HOST_ROOM); }
let HA: [long; 5] = [0; 5];
let host_fn = 0;

// Ask the browser for a character's coverage or, in colour, its R G B A pixels, in HOST:
// w | h << 12 | (dx + 2048) << 24 | (dy + 2048) << 36, or 0.
def host_draw(cp: long, size: long, colour: bool) -> long {
    if !dl.web() && !dl.macos() { return 0 }
    if host_fn == 0 {
        let name = "ui.glyph";
        let p: *long = ptr_from(ptr_addr(&name));
        let q: *byte = ptr_from(*p + 8);
        host_fn = os_call("y_os_host_sym", q, len(name));
    }
    if host_fn <= 0 { return 0 }
    HA[0] = cp;
    HA[1] = size;
    HA[2] = mem.addr(HOST);
    HA[3] = HOST_ROOM;
    HA[4] = colour ? 1 : 0;
    max(os_call("y_os_host_call", host_fn, &HA[0], 5), 0)
}
def host_pixels() -> long { mem.addr(HOST) }

def host_slot(cp: long, size: long, key: long) -> long {
    let r = host_draw(cp, size, false);
    if r == 0 { remember(key, 0, 0, 0, 0, 0, 0); return -1 }
    let w = r & 4095;
    let h = (r >> 12) & 4095;
    let s = place(w, h);
    if s < 0 { return -1 }
    let out = ptr_addr(&PIX[0]);
    for y in 0..h {
        let from: *byte = ptr_from(mem.addr(HOST) + y * w);
        let to: *byte = ptr_from(out + ((s >> 12) + y) * ATLAS + (s & 4095));
        for x in 0..w { *to = *from; to += 1; from += 1; }
    }
    remember(key, s & 4095, s >> 12, w, h, ((r >> 24) & 4095) - 2048, ((r >> 36) & 4095) - 2048)
}
