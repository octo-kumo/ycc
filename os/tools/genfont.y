// genfont.y -- generate os/assets/font8x16.bin: the 8x16 console font of Y-OS.
//
// One-off tool (run it by hand, commit its output; the build never runs it;
// os/kernel/font.y embeds the file and holds the list of EXTRAS, which must match):
//
//     ./ycc run --gc=auto os/tools/genfont.y -- [path/to/SourceCodePro-Regular.otf [OUT.bin]]
//
// Without OUT.bin the binary goes to stdout. Glyphs: ASCII, Latin-1, a few
// symbols, drawn from Source Code Pro (SIL OFL 1.1,
// https://github.com/adobe-fonts/source-code-pro) at 13 px with FreeType's
// monochrome rasteriser and the baseline on row 12; the box-drawing
// (U+2500..257F) and block (U+2580..259F) characters are drawn here, not taken
// from the font, so they meet the neighbouring cell exactly. Braille is drawn
// by the kernel (font.y).
//
// Requires libfreetype.so.6 (Linux x86-64). The rasterisation reproduces the
// former Pillow/FreeType path: FreeType's mono target, the same Pillow
// bounding-box anchor placement, and 1-bit pixels.
import dl from "../../src/y/std/ui/ui_dl.y";
import fs;

const W = 8;
const H = 16;
const DEFAULT_FONT = "/usr/share/fonts/adobe-source-code-pro-fonts/SourceCodePro-Regular.otf";
const EXTRAS: [long] = [0x2022, 0x2026, 0x2190, 0x2191, 0x2192, 0x2193, 0x2194, 0x2195,
    0x2713, 0x2717, 0x25CF, 0x25CB, 0x25A0, 0x25A1, 0x25B2, 0x25BC, 0x25C6,
    0x2605, 0x2606, 0x20AC, 0x2018, 0x2019, 0x201C, 0x201D, 0x2013, 0x2014,
    0x2264, 0x2265, 0x2260, 0x2248];

// Unicode character names U+2500..U+257F (Unicode 16), used to derive the
// arms and weights of the box-drawing glyphs.
let box_names: [str] = [
    "BOX DRAWINGS LIGHT HORIZONTAL",
    "BOX DRAWINGS HEAVY HORIZONTAL",
    "BOX DRAWINGS LIGHT VERTICAL",
    "BOX DRAWINGS HEAVY VERTICAL",
    "BOX DRAWINGS LIGHT TRIPLE DASH HORIZONTAL",
    "BOX DRAWINGS HEAVY TRIPLE DASH HORIZONTAL",
    "BOX DRAWINGS LIGHT TRIPLE DASH VERTICAL",
    "BOX DRAWINGS HEAVY TRIPLE DASH VERTICAL",
    "BOX DRAWINGS LIGHT QUADRUPLE DASH HORIZONTAL",
    "BOX DRAWINGS HEAVY QUADRUPLE DASH HORIZONTAL",
    "BOX DRAWINGS LIGHT QUADRUPLE DASH VERTICAL",
    "BOX DRAWINGS HEAVY QUADRUPLE DASH VERTICAL",
    "BOX DRAWINGS LIGHT DOWN AND RIGHT",
    "BOX DRAWINGS DOWN LIGHT AND RIGHT HEAVY",
    "BOX DRAWINGS DOWN HEAVY AND RIGHT LIGHT",
    "BOX DRAWINGS HEAVY DOWN AND RIGHT",
    "BOX DRAWINGS LIGHT DOWN AND LEFT",
    "BOX DRAWINGS DOWN LIGHT AND LEFT HEAVY",
    "BOX DRAWINGS DOWN HEAVY AND LEFT LIGHT",
    "BOX DRAWINGS HEAVY DOWN AND LEFT",
    "BOX DRAWINGS LIGHT UP AND RIGHT",
    "BOX DRAWINGS UP LIGHT AND RIGHT HEAVY",
    "BOX DRAWINGS UP HEAVY AND RIGHT LIGHT",
    "BOX DRAWINGS HEAVY UP AND RIGHT",
    "BOX DRAWINGS LIGHT UP AND LEFT",
    "BOX DRAWINGS UP LIGHT AND LEFT HEAVY",
    "BOX DRAWINGS UP HEAVY AND LEFT LIGHT",
    "BOX DRAWINGS HEAVY UP AND LEFT",
    "BOX DRAWINGS LIGHT VERTICAL AND RIGHT",
    "BOX DRAWINGS VERTICAL LIGHT AND RIGHT HEAVY",
    "BOX DRAWINGS UP HEAVY AND RIGHT DOWN LIGHT",
    "BOX DRAWINGS DOWN HEAVY AND RIGHT UP LIGHT",
    "BOX DRAWINGS VERTICAL HEAVY AND RIGHT LIGHT",
    "BOX DRAWINGS DOWN LIGHT AND RIGHT UP HEAVY",
    "BOX DRAWINGS UP LIGHT AND RIGHT DOWN HEAVY",
    "BOX DRAWINGS HEAVY VERTICAL AND RIGHT",
    "BOX DRAWINGS LIGHT VERTICAL AND LEFT",
    "BOX DRAWINGS VERTICAL LIGHT AND LEFT HEAVY",
    "BOX DRAWINGS UP HEAVY AND LEFT DOWN LIGHT",
    "BOX DRAWINGS DOWN HEAVY AND LEFT UP LIGHT",
    "BOX DRAWINGS VERTICAL HEAVY AND LEFT LIGHT",
    "BOX DRAWINGS DOWN LIGHT AND LEFT UP HEAVY",
    "BOX DRAWINGS UP LIGHT AND LEFT DOWN HEAVY",
    "BOX DRAWINGS HEAVY VERTICAL AND LEFT",
    "BOX DRAWINGS LIGHT DOWN AND HORIZONTAL",
    "BOX DRAWINGS LEFT HEAVY AND RIGHT DOWN LIGHT",
    "BOX DRAWINGS RIGHT HEAVY AND LEFT DOWN LIGHT",
    "BOX DRAWINGS DOWN LIGHT AND HORIZONTAL HEAVY",
    "BOX DRAWINGS DOWN HEAVY AND HORIZONTAL LIGHT",
    "BOX DRAWINGS RIGHT LIGHT AND LEFT DOWN HEAVY",
    "BOX DRAWINGS LEFT LIGHT AND RIGHT DOWN HEAVY",
    "BOX DRAWINGS HEAVY DOWN AND HORIZONTAL",
    "BOX DRAWINGS LIGHT UP AND HORIZONTAL",
    "BOX DRAWINGS LEFT HEAVY AND RIGHT UP LIGHT",
    "BOX DRAWINGS RIGHT HEAVY AND LEFT UP LIGHT",
    "BOX DRAWINGS UP LIGHT AND HORIZONTAL HEAVY",
    "BOX DRAWINGS UP HEAVY AND HORIZONTAL LIGHT",
    "BOX DRAWINGS RIGHT LIGHT AND LEFT UP HEAVY",
    "BOX DRAWINGS LEFT LIGHT AND RIGHT UP HEAVY",
    "BOX DRAWINGS HEAVY UP AND HORIZONTAL",
    "BOX DRAWINGS LIGHT VERTICAL AND HORIZONTAL",
    "BOX DRAWINGS LEFT HEAVY AND RIGHT VERTICAL LIGHT",
    "BOX DRAWINGS RIGHT HEAVY AND LEFT VERTICAL LIGHT",
    "BOX DRAWINGS VERTICAL LIGHT AND HORIZONTAL HEAVY",
    "BOX DRAWINGS UP HEAVY AND DOWN HORIZONTAL LIGHT",
    "BOX DRAWINGS DOWN HEAVY AND UP HORIZONTAL LIGHT",
    "BOX DRAWINGS VERTICAL HEAVY AND HORIZONTAL LIGHT",
    "BOX DRAWINGS LEFT UP HEAVY AND RIGHT DOWN LIGHT",
    "BOX DRAWINGS RIGHT UP HEAVY AND LEFT DOWN LIGHT",
    "BOX DRAWINGS LEFT DOWN HEAVY AND RIGHT UP LIGHT",
    "BOX DRAWINGS RIGHT DOWN HEAVY AND LEFT UP LIGHT",
    "BOX DRAWINGS DOWN LIGHT AND UP HORIZONTAL HEAVY",
    "BOX DRAWINGS UP LIGHT AND DOWN HORIZONTAL HEAVY",
    "BOX DRAWINGS RIGHT LIGHT AND LEFT VERTICAL HEAVY",
    "BOX DRAWINGS LEFT LIGHT AND RIGHT VERTICAL HEAVY",
    "BOX DRAWINGS HEAVY VERTICAL AND HORIZONTAL",
    "BOX DRAWINGS LIGHT DOUBLE DASH HORIZONTAL",
    "BOX DRAWINGS HEAVY DOUBLE DASH HORIZONTAL",
    "BOX DRAWINGS LIGHT DOUBLE DASH VERTICAL",
    "BOX DRAWINGS HEAVY DOUBLE DASH VERTICAL",
    "BOX DRAWINGS DOUBLE HORIZONTAL",
    "BOX DRAWINGS DOUBLE VERTICAL",
    "BOX DRAWINGS DOWN SINGLE AND RIGHT DOUBLE",
    "BOX DRAWINGS DOWN DOUBLE AND RIGHT SINGLE",
    "BOX DRAWINGS DOUBLE DOWN AND RIGHT",
    "BOX DRAWINGS DOWN SINGLE AND LEFT DOUBLE",
    "BOX DRAWINGS DOWN DOUBLE AND LEFT SINGLE",
    "BOX DRAWINGS DOUBLE DOWN AND LEFT",
    "BOX DRAWINGS UP SINGLE AND RIGHT DOUBLE",
    "BOX DRAWINGS UP DOUBLE AND RIGHT SINGLE",
    "BOX DRAWINGS DOUBLE UP AND RIGHT",
    "BOX DRAWINGS UP SINGLE AND LEFT DOUBLE",
    "BOX DRAWINGS UP DOUBLE AND LEFT SINGLE",
    "BOX DRAWINGS DOUBLE UP AND LEFT",
    "BOX DRAWINGS VERTICAL SINGLE AND RIGHT DOUBLE",
    "BOX DRAWINGS VERTICAL DOUBLE AND RIGHT SINGLE",
    "BOX DRAWINGS DOUBLE VERTICAL AND RIGHT",
    "BOX DRAWINGS VERTICAL SINGLE AND LEFT DOUBLE",
    "BOX DRAWINGS VERTICAL DOUBLE AND LEFT SINGLE",
    "BOX DRAWINGS DOUBLE VERTICAL AND LEFT",
    "BOX DRAWINGS DOWN SINGLE AND HORIZONTAL DOUBLE",
    "BOX DRAWINGS DOWN DOUBLE AND HORIZONTAL SINGLE",
    "BOX DRAWINGS DOUBLE DOWN AND HORIZONTAL",
    "BOX DRAWINGS UP SINGLE AND HORIZONTAL DOUBLE",
    "BOX DRAWINGS UP DOUBLE AND HORIZONTAL SINGLE",
    "BOX DRAWINGS DOUBLE UP AND HORIZONTAL",
    "BOX DRAWINGS VERTICAL SINGLE AND HORIZONTAL DOUBLE",
    "BOX DRAWINGS VERTICAL DOUBLE AND HORIZONTAL SINGLE",
    "BOX DRAWINGS DOUBLE VERTICAL AND HORIZONTAL",
    "BOX DRAWINGS LIGHT ARC DOWN AND RIGHT",
    "BOX DRAWINGS LIGHT ARC DOWN AND LEFT",
    "BOX DRAWINGS LIGHT ARC UP AND LEFT",
    "BOX DRAWINGS LIGHT ARC UP AND RIGHT",
    "BOX DRAWINGS LIGHT DIAGONAL UPPER RIGHT TO LOWER LEFT",
    "BOX DRAWINGS LIGHT DIAGONAL UPPER LEFT TO LOWER RIGHT",
    "BOX DRAWINGS LIGHT DIAGONAL CROSS",
    "BOX DRAWINGS LIGHT LEFT",
    "BOX DRAWINGS LIGHT UP",
    "BOX DRAWINGS LIGHT RIGHT",
    "BOX DRAWINGS LIGHT DOWN",
    "BOX DRAWINGS HEAVY LEFT",
    "BOX DRAWINGS HEAVY UP",
    "BOX DRAWINGS HEAVY RIGHT",
    "BOX DRAWINGS HEAVY DOWN",
    "BOX DRAWINGS LIGHT LEFT AND HEAVY RIGHT",
    "BOX DRAWINGS LIGHT UP AND HEAVY DOWN",
    "BOX DRAWINGS HEAVY LEFT AND LIGHT RIGHT",
    "BOX DRAWINGS HEAVY UP AND LIGHT DOWN"
];

def fail(msg: str) -> void {
    eprintln("genfont: ", msg);
    exit(1);
};

// FreeType on Linux x86-64: FT_FaceRec.glyph is at 152, FT_GlyphSlotRec's
// bitmap at 152, bitmap_left/top at 192/196, and bitmap.pitch/buffer inside
// FT_Bitmap at 8/16 (see FreeType 2.13 headers).
let ft_lib: [long; 1] = [0; 1];
let ft_face: [long; 1] = [0; 1];
let ft_get_char_index: long = 0;
let ft_load_glyph: long = 0;
let ft_get_glyph: long = 0;
let ft_get_cbox: long = 0;
let ft_done_glyph: long = 0;

def rd64(addr: long) -> long {
    let p: *long = ptr_from(addr);
    *p
};

def rd32(addr: long) -> long {
    let p: *u32 = ptr_from(addr);
    *p as long
};

def rds32(addr: long) -> long {
    let v = rd32(addr);
    if v >= 2147483648 { v - 4294967296 } else { v }
};

def rd8(addr: long) -> long {
    let p: *byte = ptr_from(addr);
    *p as long
};

def pixel(x: long) -> long {
    ((x + 32) & -64) >> 6
};

def ft_sym(name: str) -> long {
    let p = dl.sym("libfreetype.so.6", name);
    if p == 0 { fail("libfreetype.so.6 lacks " + name); };
    p
};

def init_font(path: str) -> void {
    if !dl.ready() { fail("cannot load Linux shared libraries for FreeType"); };
    let init = ft_sym("FT_Init_FreeType");
    let new_face = ft_sym("FT_New_Face");
    let set_size = ft_sym("FT_Set_Char_Size");
    ft_get_char_index = ft_sym("FT_Get_Char_Index");
    ft_load_glyph = ft_sym("FT_Load_Glyph");
    ft_get_glyph = ft_sym("FT_Get_Glyph");
    ft_get_cbox = ft_sym("FT_Glyph_Get_CBox");
    ft_done_glyph = ft_sym("FT_Done_Glyph");

    let err = dl.call1(init, ptr_addr(&ft_lib[0]));
    if err != 0 { fail("FT_Init_FreeType failed (" + (err as str) + ")"); };
    let cpath = dl.cstr(path);
    err = dl.call4(new_face, ft_lib[0], cpath, 0, ptr_addr(&ft_face[0]));
    if err != 0 { fail("cannot open font " + path + " (FT_New_Face " + (err as str) + ")"); };

    // 13 px at 72 dpi, matching Pillow's nominal size request.
    let a: [long; 5] = [0; 5];
    a[0] = ft_face[0];
    a[1] = 13 * 64;
    a[2] = 13 * 64;
    a[3] = 72;
    a[4] = 72;
    err = dl.call(set_size, &a[0], 5);
    if err != 0 { fail("FT_Set_Char_Size failed (" + (err as str) + ")"); };
};

// The glyph bitmap placed on the 8x16 cell with the left baseline at (0, 12).
// Returns 16 row values, high bit leftmost, or none when the font has no
// visible glyph.
def from_font(cp: long) -> [long]? {
    // Pillow's Raqm layout omits default-ignorable U+00AD, leaving no pixels
    // and therefore Latin-1's notdef fallback.
    if cp == 0xad { return none; };
    let gid = dl.call2(ft_get_char_index, ft_face[0], cp);
    let e0 = dl.call3(ft_load_glyph, ft_face[0], gid, 0x20000);
    if e0 != 0 {
        fail("FT_Load_Glyph failed for U+" + (cp as str) + " (" + (e0 as str) + ")");
    };
    let slot = rd64(ft_face[0] + 152);
    let glyph: [long; 1] = [0; 1];
    let ge = dl.call2(ft_get_glyph, slot, ptr_addr(&glyph[0]));
    if ge != 0 {
        fail("FT_Get_Glyph failed for U+" + (cp as str) + " (" + (ge as str) + ")");
    };
    let box: [long; 4] = [0; 4];
    dl.call3(ft_get_cbox, glyph[0], 3, ptr_addr(&box[0]));
    dl.call1(ft_done_glyph, glyph[0]);

    let adv = rd64(slot + 80);
    let x_max = max(0, max(pixel(adv), box[2]));
    let x_min = min(0, box[0]);
    let y_max = max(0, box[3]);
    let y_min = min(0, box[1]);
    let mw = x_max - x_min;
    let mh = y_max - y_min;

    let rows: [long] = [];
    for y in 0..H { rows += 0; };
    let e1 = dl.call3(ft_load_glyph, ft_face[0], gid, 0x20004);
    if e1 != 0 {
        fail("FT_Load_Glyph render failed for U+" + (cp as str) + " (" + (e1 as str) + ")");
    };
    if mw > 0 && mh > 0 {
        let slot2 = rd64(ft_face[0] + 152);
        let bm = slot2 + 152;
        let bmrows = rd32(bm);
        let bw = rd32(bm + 4);
        let pitch = rds32(bm + 8);
        let buf = rd64(bm + 16);
        let pmode = (rd32(bm + 24) >>> 16) & 255;
        if pmode != 1 { fail("unsupported FreeType bitmap pixel mode " + (pmode as str)); };
        if pitch < 0 { fail("unsupported negative FreeType bitmap pitch"); };
        let left = rds32(slot2 + 192);
        let top = rds32(slot2 + 196);
        let x_min_r = min(0, left);
        let y_max_r = max(0, top);
        let xx = left - x_min_r;
        let yy = y_max_r - top;
        for by in 0..bmrows {
            let maskrow = yy + by;
            if maskrow >= 0 && maskrow < mh {
                let cy = 12 - y_max + maskrow;
                if cy >= 0 && cy < H {
                    for bx in 0..bw {
                        let maskcol = xx + bx;
                        if maskcol >= 0 && maskcol < mw {
                            let cx = x_min + maskcol;
                            if cx >= 0 && cx < W {
                                let bits = rd8(buf + by * pitch + (bx >> 3));
                                if (bits & (0x80 >> (bx & 7))) != 0 {
                                    rows[cy] |= 0x80 >> cx;
                                };
                            };
                        };
                    };
                };
            };
        };
    };
    let any = false;
    for y in 0..H { if rows[y] != 0 { any = true; }; };
    if cp != 32 && !any { return none; };
    some(rows)
};

def blank() -> [long] {
    let g: [long] = [];
    for i in 0..128 { g += 0; };
    g
};

def pack(g: [long]) -> [long] {
    let out: [long] = [];
    for y in 0..H {
        let v = 0;
        for x in 0..W {
            if g[y * W + x] != 0 { v |= 0x80 >> x; };
        };
        out += v;
    };
    out
};

def hline(g: [long], y: long, a: long, b: long) -> void {
    for x in a..b + 1 { g[y * W + x] = 1; };
};

def vline(g: [long], x: long, a: long, b: long) -> void {
    for y in a..b + 1 { g[y * W + x] = 1; };
};

def fill_rect(g: [long], x0: long, y0: long, x1: long, y1: long) -> void {
    for y in y0..y1 {
        for x in x0..x1 { g[y * W + x] = 1; };
    };
};

def is_weight(w: str) -> bool {
    w == "LIGHT" || w == "HEAVY" || w == "SINGLE" || w == "DOUBLE"
};

def weight_of(w: str) -> long {
    if w == "LIGHT" || w == "SINGLE" { 1 }
    else if w == "HEAVY" { 2 }
    else if w == "DOUBLE" { 3 }
    else { 0 }
};

def thickness(a: long) -> long {
    if a == 2 { 2 } else { 1 }
};

// A box-drawing character from its name: arms (left, right, up, down) of
// weight 0/1/2/3 (none/light/heavy/double).
def box(cp: long) -> [long] {
    let name = box_names[cp - 0x2500];
    let words = name.replace("BOX DRAWINGS ", "").split(" ");
    if "DIAGONAL" in words {
        let g = blank();
        for y in 0..H {
            let xr = (y * 7 + 7) / 15;
            if name.contains("CROSS") || name.contains("RIGHT TO LOWER LEFT") {
                g[y * W + (7 - xr)] = 1;
            };
            if name.contains("CROSS") || name.contains("LEFT TO LOWER RIGHT") {
                g[y * W + xr] = 1;
            };
        };
        return pack(g);
    };
    let groups = join(words, " ").replace("ARC ", "LIGHT ").split(" AND ");
    let lead = "";
    for w in words {
        if is_weight(w) { lead = w; break; };
    };
    let L = 0;
    let R = 0;
    let U = 0;
    let D = 0;
    for grp in groups {
        let gw = grp.split(" ");
        let mod = 0;
        for w in gw {
            if is_weight(w) { mod = weight_of(w); break; };
        };
        if mod == 0 { mod = lead == "" ? 1 : weight_of(lead); };
        if mod == 0 { mod = 1; };
        for w in gw {
            if w == "LEFT" || w == "HORIZONTAL" { L = mod; };
            if w == "RIGHT" || w == "HORIZONTAL" { R = mod; };
            if w == "UP" || w == "VERTICAL" { U = mod; };
            if w == "DOWN" || w == "VERTICAL" { D = mod; };
        };
    };
    let g = blank();
    if L == 3 || R == 3 || U == 3 || D == 3 {
        if L != 0 { L = 3; };
        if R != 0 { R = 3; };
        if U != 0 { U = 3; };
        if D != 0 { D = 3; };
        if L != 0 || R != 0 {
            let a = if L != 0 { 0 } else { 2 };
            let b = if R != 0 { 7 } else { 5 };
            if U == 0 {
                hline(g, 6, a, b);
            } else {
                if L != 0 { hline(g, 6, 0, 2); };
                if R != 0 { hline(g, 6, 5, 7); };
            };
            if D == 0 {
                hline(g, 9, a, b);
            } else {
                if L != 0 { hline(g, 9, 0, 2); };
                if R != 0 { hline(g, 9, 5, 7); };
            };
        };
        if U != 0 || D != 0 {
            let c = if U != 0 { 0 } else { 6 };
            let d = if D != 0 { 15 } else { 9 };
            if L != 0 {
                vline(g, 2, c, 6);
                vline(g, 2, 9, d);
            } else {
                vline(g, 2, c, d);
            };
            if R != 0 {
                vline(g, 5, c, 6);
                vline(g, 5, 9, d);
            } else {
                vline(g, 5, c, d);
            };
        };
        return pack(g);
    };
    if L != 0 {
        for t in 0..thickness(L) {
            for x in 0.. (4 + (if L == 2 { 1 } else { 0 })) { g[(7 + t) * W + x] = 1; };
        };
    };
    if R != 0 {
        for t in 0..thickness(R) {
            for x in 3..8 { g[(7 + t) * W + x] = 1; };
        };
    };
    if U != 0 {
        for t in 0..thickness(U) {
            for y in 0.. (8 + (if U == 2 { 1 } else { 0 })) { g[y * W + 3 + t] = 1; };
        };
    };
    if D != 0 {
        for t in 0..thickness(D) {
            for y in 7..16 { g[y * W + 3 + t] = 1; };
        };
    };
    pack(g)
};

def block(cp: long) -> [long] {
    let g = blank();
    if cp == 0x2580 {
        fill_rect(g, 0, 0, W, 8);
    } else if cp >= 0x2581 && cp <= 0x2588 {
        let n = cp - 0x2580;
        fill_rect(g, 0, 16 - 2 * n, W, 16);
    } else if cp >= 0x2589 && cp <= 0x258f {
        fill_rect(g, 0, 0, 8 - (cp - 0x2588), 16);
    } else if cp == 0x2590 {
        fill_rect(g, 4, 0, 8, 16);
    } else if cp == 0x2591 {
        // 25%: every other row, alternating column offset.
        let y = 0;
        while y < H {
            let x = ((y / 2) % 2) * 2;
            while x < W {
                g[y * W + x] = 1;
                x += 4;
            };
            y += 2;
        };
    } else if cp == 0x2592 {
        for y in 0..H {
            for x in 0..W {
                g[y * W + x] = if (x + y) % 2 == 0 { 1 } else { 0 };
            };
        };
    } else if cp == 0x2593 {
        for y in 0..H {
            for x in 0..W {
                g[y * W + x] = if (x % 2 == 1 && y % 2 == 1 && (x / 2 + y / 2) % 2 == 0) { 0 } else { 1 };
            };
        };
    } else if cp == 0x2594 {
        fill_rect(g, 0, 0, W, 2);
    } else if cp == 0x2595 {
        fill_rect(g, 7, 0, W, 16);
    } else {
        let qs: [str] = ["LL", "LR", "UL", "UL LL LR", "UL LR",
            "UL UR LL", "UL UR LR", "UR", "UR LL", "UR LL LR"];
        let q = qs[cp - 0x2596];
        for part in q.split(" ") {
            fill_rect(g,
                if part[1] == 'L' { 0 } else { 4 },
                if part[0] == 'U' { 0 } else { 8 },
                if part[1] == 'L' { 4 } else { 8 },
                if part[0] == 'U' { 8 } else { 16 });
        };
    };
    pack(g)
};

def notdef() -> [long] {
    let g = blank();
    for y in 2..14 {
        for x in 1..7 {
            if y == 2 || y == 13 || x == 1 || x == 6 { g[y * W + x] = 1; };
        };
    };
    pack(g)
};

def push_glyph(out: [byte], rows: [long]) -> void {
    for y in 0..H { out += rows[y] as byte; };
};

let args = argv();
if len(args) > 3 {
    eprintln("usage: genfont.y [FONT.otf [OUT.bin]]");
    exit(2);
}
let font_path = if len(args) > 1 { args[1] } else { DEFAULT_FONT };
let out_path = if len(args) > 2 { args[2] } else { "" };

init_font(font_path);
let out: [byte] = [];

for cp in 32..127 {
    if let some(rows) = from_font(cp) {
        push_glyph(out, rows);
    } else {
        fail("the font lacks ASCII U+" + (cp as str));
    };
};
for cp in 0xA0..0x100 {
    if let some(rows) = from_font(cp) {
        push_glyph(out, rows);
    } else {
        push_glyph(out, notdef());
    };
};
for cp in 0x2500..0x2580 { push_glyph(out, box(cp)); };
for cp in 0x2580..0x25A0 { push_glyph(out, block(cp)); };

let extra_cps: [long] = [];
for cp in EXTRAS {
    if let some(rows) = from_font(cp) {
        extra_cps += cp;
        push_glyph(out, rows);
    };
};
if extra_cps.length != EXTRAS.length {
    fail("the font lacks an extra glyph: update EXTRAS and font.y's font_extra");
};
for i in 0..EXTRAS.length {
    if extra_cps[i] != EXTRAS[i] {
        fail("the font lacks an extra glyph: update EXTRAS and font.y's font_extra");
    };
};
push_glyph(out, notdef());
if out.length != 382 * 16 {
    fail("font.y's FONT_NOTDEF and font_bits size assume 382 glyphs, got " + (out.length / 16) as str);
};

if out_path == "" || out_path == "-" {
    if let { error: e } = fs.stdout().write_all(out) {
        fail("cannot write stdout: " + e.operation + " (" + (e.code as str) + ")");
    };
} else if let { error: e } = fs.write(out_path, out) {
    fail("cannot write " + out_path + ": " + e.operation + " (" + (e.code as str) + ")");
};
