// mkfonts.y -- build src/y/std/ui/assets from the upstream fonts.
//
// Usage:
//   ./ycc run --gc=auto src/tools/ui/mkfonts.y -- \
//       INTER_DIR JETBRAINS_MONO.ttf LUCIDE.ttf LUCIDE_CODEPOINTS.json [OUT_DIR]
//   ./ycc run src/tools/ui/mkfonts.y -- --text NotoSerif-SemiCondensedBold.ttf \
//       src/y/std/ui/assets/Serif-Bold.ttf
//
// INTER_DIR contains Inter-Regular.ttf, Inter-Medium.ttf and Inter-SemiBold.ttf.
// Each font is cut to the characters below, loses its hinting and layout tables,
// and gets its pair kerning (GPOS) flattened into an old-style `kern` table:
// ui_font.y reads glyf, cmap, hmtx and kern, and nothing else. Lucide is cut to
// ICONS and its glyphs are renumbered to U+E000.. in the order of icons.txt.
//
// OUT_DIR defaults to src/y/std/ui/assets (relative to this checkout). Inputs must
// be single-font TrueType sfnt files with glyf/loca outlines and Unicode cmap
// formats 0, 4, 6, 12 or 13. GPOS kerning in lookup type 2 (PairPos formats 1 and
// 2, including Extension type 9) is flattened; legacy `kern` tables are ignored.
// CFF/OTTO, TTC, WOFF/WOFF2 and variable-font tables (fvar/gvar) are rejected.
//
// Computed failure text is written as `fail "" + (...)` because contextual `fail`
// requires a literal or another primary expression on its right.

import std.env;
import std.fs;
import std.json;
import std.path;
import std.sort;

const LIMIT_BYTES = 64 * 1024 * 1024;
const JSON_LIMIT = 16 * 1024 * 1024;

const TAG_HEAD = 0x68656164;
const TAG_HHEA = 0x68686561;
const TAG_MAXP = 0x6d617870;
const TAG_HMTX = 0x686d7478;
const TAG_CMAP = 0x636d6170;
const TAG_LOCA = 0x6c6f6361;
const TAG_GLYF = 0x676c7966;
const TAG_NAME = 0x6e616d65;
const TAG_POST = 0x706f7374;
const TAG_OS2 = 0x4f532f32;
const TAG_GPOS = 0x47504f53;
const TAG_KERN = 0x6b65726e;

const USAGE = "Usage: ./ycc run --gc=auto src/tools/ui/mkfonts.y -- INTER_DIR JETBRAINS_MONO.ttf LUCIDE.ttf LUCIDE_CODEPOINTS.json [OUT_DIR]\n\n"
+ "       ./ycc run src/tools/ui/mkfonts.y -- --text INPUT.ttf OUTPUT.ttf\n\n"
+ "Build src/y/std/ui/assets from the upstream fonts (or write the same files to OUT_DIR).\n\n"
+ "Each font is cut to the characters below, loses its hinting and layout tables, and\n"
+ "gets its pair kerning (GPOS) flattened into an old-style `kern` table: ui_font.y\n"
+ "reads glyf, cmap, hmtx and kern, and nothing else. Lucide is cut to ICONS and its\n"
+ "glyphs are renumbered to U+E000.. in the order of icons.txt.\n\n"
+ "Supported inputs: single-font TrueType sfnt (glyf outlines), Unicode cmap formats\n"
+ "0, 4, 6, 12 and 13, and GPOS PairPos kerning (lookup types 2 and 9). CFF/OTTO, TTC,\n"
+ "WOFF/WOFF2 and variable-font deltas are not supported. OUT_DIR defaults to\n"
+ "src/y/std/ui/assets in this checkout.";

const ICONS: [str] = [
    "activity", "alert-circle", "alert-triangle", "align-center", "align-justify", "align-left", "align-right", "archive", "arrow-down",
    "arrow-left", "arrow-right", "arrow-up", "arrow-up-right", "at-sign", "badge-check", "ban", "bar-chart", "battery", "bell", "bell-off", "bold", "book", "book-open",
    "bookmark", "bot", "box", "braces", "briefcase", "brush", "bug", "building", "calculator", "calendar", "camera", "chart-line", "chart-pie", "check", "check-check",
    "chevron-down", "chevron-left", "chevron-right", "chevron-up", "chevrons-left", "chevrons-right", "chevrons-up-down", "circle", "circle-check",
    "circle-dot", "circle-help", "circle-play", "circle-plus", "circle-user", "circle-x", "clipboard", "clock", "cloud", "cloud-upload", "code", "coffee", "columns-2",
    "command", "compass", "copy", "corner-down-left", "cpu", "credit-card", "crop", "database", "disc", "dollar-sign", "download", "droplet", "ellipsis",
    "ellipsis-vertical", "eraser", "external-link", "eye", "eye-off", "feather", "file", "file-code", "file-plus", "file-text", "files", "filter", "flag", "flame",
    "folder", "folder-open", "folder-plus", "function-square", "gauge", "gift", "git-branch", "git-commit", "git-merge", "git-pull-request", "globe", "grid-2x2",
    "grip-vertical", "hammer", "hard-drive", "hash", "headphones", "heart", "hexagon", "highlighter", "history", "home", "image", "inbox", "info", "italic", "key", "keyboard",
    "lamp", "languages", "laptop", "layers", "layout-dashboard", "layout-grid", "leaf", "library", "life-buoy", "lightbulb", "link", "list", "list-checks", "list-ordered",
    "list-todo", "loader", "loader-circle", "lock", "log-in", "log-out", "mail", "map", "map-pin", "maximize", "maximize-2", "menu", "message-circle",
    "message-square", "mic", "mic-off", "minimize-2", "minus", "monitor", "moon", "more-horizontal", "mouse-pointer", "move", "music", "navigation", "network",
    "newspaper", "octagon-alert", "package", "palette", "panel-bottom", "panel-left", "panel-right", "paperclip", "pause", "pen", "pencil", "phone", "pie-chart",
    "pin", "pipette", "play", "plug", "plus", "power", "printer", "puzzle", "quote", "radio", "receipt", "redo", "refresh-cw", "repeat", "rocket", "rotate-ccw", "rotate-cw", "rss",
    "ruler", "save", "scissors", "search", "send", "server", "settings", "share", "share-2", "shield", "shield-check", "shopping-bag", "shopping-cart", "shuffle",
    "sidebar", "skip-back", "skip-forward", "sliders-horizontal", "smartphone", "smile", "sparkles", "square", "square-check", "square-terminal", "star",
    "stop-circle", "strikethrough", "sun", "table", "tag", "target", "terminal", "text-cursor", "thermometer", "thumbs-down", "thumbs-up", "timer", "toggle-left",
    "trash", "trash-2", "trending-down", "trending-up", "triangle", "triangle-alert", "trophy", "truck", "tv", "type", "umbrella", "underline", "undo", "unlink", "unlock",
    "upload", "user", "user-check", "user-plus", "users", "video", "volume", "volume-2", "volume-x", "wallet", "wand", "wand-sparkles", "watch", "wifi", "wifi-off", "wind",
    "wrench", "x", "zap", "zoom-in", "zoom-out"
];

type Table = { off: long, len: long };
type Face = {
    path: str,
    b: [byte],
    head: long,
    hhea: long,
    maxp: long,
    hmtx: long,
    cmap: long,
    cmap_sub: long,
    cmap_sub_end: long,
    cmap_fmt: long,
    loca: long,
    glyf: long,
    glyf_len: long,
    name: long,
    name_len: long,
    post: long,
    os2: long,
    os2_len: long,
    gpos: long,
    gpos_len: long,
    num: long,
    nhm: long,
    upem: long,
    loca_long: bool
};
type Entry = { code: long, gid: long };
type Selection = { keep: [bool], old: [long], new_of: [long] };
type GlyphInfo = {
    empty: bool,
    composite: bool,
    ncont: long,
    npoints: long,
    xmin: long,
    ymin: long,
    xmax: long,
    ymax: long,
    comp: [long]
};
type BuiltFont = { data: [byte], glyphs: long, pairs: long, size: long };
type BuiltFile = { filename: str, built: BuiltFont };
type IconsBuilt = { built: BuiltFont, have: [str], missing: [str] };
type OutTable = { tag: long, data: [byte] };
type ByteTable = { data: [byte], count: long };
type KernRow = { key: long, left: long, right: long, val: long };
type Segment = { start: long, end: long, delta: long, array_pos: long, array_len: long };
type NameRec = { platform: long, enc: long, lang: long, nid: long, data: [byte] };

// ---------------------------------------------------------------- bytes ----

def u16(b: [byte], p: long) -> long { (b[p] as long) << 8 | (b[p + 1] as long) }
def i16(b: [byte], p: long) -> long {
    let v = u16(b, p);
    if v >= 32768 { v - 65536 } else { v }
};
def u32(b: [byte], p: long) -> long {
    (b[p] as long) << 24 | (b[p + 1] as long) << 16 | (b[p + 2] as long) << 8 | (b[p + 3] as long)
};

def put_u16(out: [byte], v: long) -> void {
    out += ((v >> 8) & 255) as byte;
    out += (v & 255) as byte;
};
def put_i16(out: [byte], v: long) -> void { put_u16(out, v & 0xffff) };
def put_u32(out: [byte], v: long) -> void {
    out += ((v >> 24) & 255) as byte;
    out += ((v >> 16) & 255) as byte;
    out += ((v >> 8) & 255) as byte;
    out += (v & 255) as byte;
};
def set_u16(buf: [byte], p: long, v: long) -> void {
    buf[p] = ((v >> 8) & 255) as byte;
    buf[p + 1] = (v & 255) as byte;
};
def set_i16(buf: [byte], p: long, v: long) -> void { set_u16(buf, p, v & 0xffff) };

def filled_bool(n: long, v: bool) -> [bool] {
    let a: [bool] = [];
    for _i in 0..n { a += v; };
    a
};
def filled_long(n: long, v: long) -> [long] {
    let a: [long] = [];
    for _i in 0..n { a += v; };
    a
};

// --------------------------------------------------------------- tables ----

def find_table(b: [byte], tag: long) -> Table? {
    let n = u16(b, 4);
    for i in 0..n {
        let r = 12 + i * 16;
        if u32(b, r) == tag { return some({ off: u32(b, r + 8), len: u32(b, r + 12) }); };
    };
    none
};

def require_table(b: [byte], tag: long, name: str, min_len: long) -> Result<Table, str> {
    let found = find_table(b, tag);
    let some(t) = found else { fail "" + ("missing " + name + " table"); };
    if t.len < min_len { fail "" + (name + " table is too short: " + t.len as str + " bytes"); };
    { value: t }
};

def loca_get(b: [byte], loca: long, long_fmt: bool, gid: long) -> long {
    if long_fmt { u32(b, loca + gid * 4) } else { u16(b, loca + gid * 2) * 2 }
};

type CmapPick = { sub: long, fmt: long, end: long };

def pick_cmap(b: [byte], cm: Table) -> Result<CmapPick, str> {
    if cm.len < 4 { fail "" + ("cmap table is too short"); };
    let n = u16(b, cm.off + 2);
    if 4 + n * 8 > cm.len { fail "" + ("cmap record list runs past the table"); };
    let plats = [3, 0, 0, 3, 0, 0, 0, 0];
    let encs = [10, 6, 4, 1, 3, 2, 1, 0];
    for k in 0..len(plats) {
        let rel = -1;
        for i in 0..n {
            let r = cm.off + 4 + i * 8;
            if u16(b, r) == plats[k] && u16(b, r + 2) == encs[k] && rel < 0 {
                rel = u32(b, r + 4);
            };
        };
        if rel >= 0 {
            if rel < 4 || rel + 4 > cm.len { fail "" + ("cmap subtable offset is out of range"); };
            let sub = cm.off + rel;
            let fmt = u16(b, sub);
            if fmt == 0 {
                if rel + 6 > cm.len { fail "" + ("cmap format 0 subtable is truncated"); };
                let ln = u16(b, sub + 2);
                if ln < 262 || rel + ln > cm.len { fail "" + ("cmap format 0 subtable has an invalid length"); };
                return { value: { sub: sub, fmt: fmt, end: sub + ln } };
            } else if fmt == 4 {
                if rel + 14 > cm.len { fail "" + ("cmap format 4 subtable is truncated"); };
                let ln = u16(b, sub + 2);
                let sc = u16(b, sub + 6) / 2;
                if sc < 1 || ln < 16 + 8 * sc || rel + ln > cm.len { fail "" + ("cmap format 4 subtable has an invalid length"); };
                return { value: { sub: sub, fmt: fmt, end: sub + ln } };
            } else if fmt == 6 {
                if rel + 10 > cm.len { fail "" + ("cmap format 6 subtable is truncated"); };
                let ln = u16(b, sub + 2);
                let count = u16(b, sub + 8);
                if ln < 10 + count * 2 || rel + ln > cm.len { fail "" + ("cmap format 6 subtable has an invalid length"); };
                return { value: { sub: sub, fmt: fmt, end: sub + ln } };
            } else if fmt == 12 || fmt == 13 {
                if rel + 16 > cm.len { fail "" + ("cmap format 12/13 subtable is truncated"); };
                let ln = u32(b, sub + 4);
                let groups = u32(b, sub + 12);
                if ln < 16 || groups > (ln - 16) / 12 || rel + ln > cm.len {
                    fail "" + ("cmap format 12/13 subtable has an invalid length");
                };
                return { value: { sub: sub, fmt: fmt, end: sub + ln } };
            } else {
                fail "" + ("unsupported cmap subtable format " + fmt as str);
            };
        };
    };
    fail "" + ("no supported Unicode cmap subtable");
};

def cmap_gid(f: Face, cp: long) -> long {
    let b = f.b;
    let sub = f.cmap_sub;
    if cp < 0 { return 0; };
    if f.cmap_fmt == 0 {
        if cp > 255 { return 0; };
        let g = b[sub + 6 + cp] as long;
        return g;
    } else if f.cmap_fmt == 6 {
        let first = u16(b, sub + 6);
        let count = u16(b, sub + 8);
        if cp < first || cp >= first + count { return 0; };
        let g = u16(b, sub + 10 + (cp - first) * 2);
        return if g == 0 { 0 } else { g };
    } else if f.cmap_fmt == 4 {
        if cp > 65535 { return 0; };
        let sc = u16(b, sub + 6) / 2;
        let end0 = sub + 14;
        let start0 = end0 + sc * 2 + 2;
        let delta0 = start0 + sc * 2;
        let ro0 = delta0 + sc * 2;
        let lo = 0;
        let hi = sc - 1;
        while lo <= hi {
            let mid = (lo + hi) / 2;
            let e = u16(b, end0 + mid * 2);
            if cp > e { lo = mid + 1; } else { hi = mid - 1; };
        };
        if lo >= sc { return 0; };
        let start = u16(b, start0 + lo * 2);
        if cp < start { return 0; };
        let delta = i16(b, delta0 + lo * 2);
        let ro = u16(b, ro0 + lo * 2);
        let g = 0;
        if ro == 0 {
            g = (cp + delta) & 0xffff;
        } else {
            let addr = ro0 + lo * 2 + ro + (cp - start) * 2;
            if addr < sub || addr + 2 > f.cmap_sub_end { return 0; };
            let raw = u16(b, addr);
            if raw == 0 { return 0; };
            g = (raw + delta) & 0xffff;
        };
        if g <= 0 || g >= f.num { return 0; };
        g
    } else if f.cmap_fmt == 12 || f.cmap_fmt == 13 {
        let groups = u32(b, sub + 12);
        let lo = 0;
        let hi = groups - 1;
        while lo <= hi {
            let mid = (lo + hi) / 2;
            let gpos = sub + 16 + mid * 12;
            let start = u32(b, gpos);
            let end = u32(b, gpos + 4);
            if cp < start { hi = mid - 1; }
            else if cp > end { lo = mid + 1; }
            else {
                let base = u32(b, gpos + 8);
                let g = if f.cmap_fmt == 13 { base } else { base + cp - start };
                if g <= 0 || g >= f.num { return 0; };
                return g;
            };
        };
        0
    } else {
        0
    }
};

// ----------------------------------------------------------------- load ----

def load_face(path: str) -> Result<Face, str> {
    let b: [byte] = [];
    match fs.read(path, LIMIT_BYTES) {
        { value: d } => { b = d; },
        { error: e } => { fail "" + (path + ": " + e.operation + " failed (" + e.code as str + ")"); }
    };
    if len(b) < 12 { fail "" + (path + ": truncated sfnt header"); };
    let sfnt = u32(b, 0);
    if sfnt == 0x4f54544f { fail "" + (path + ": CFF/OTTO outlines are not supported; need a TrueType glyf font"); };
    if sfnt == 0x74746366 { fail "" + (path + ": TrueType collections (TTC) are not supported"); };
    if sfnt == 0x774f4646 || sfnt == 0x774f4632 { fail "" + (path + ": WOFF/WOFF2 wrappers are not supported; decode to TTF first"); };
    if sfnt != 0x00010000 && sfnt != 0x74727565 { fail "" + (path + ": unsupported sfnt version " + sfnt as str); };
    let nt = u16(b, 4);
    if 12 + nt * 16 > len(b) { fail "" + (path + ": truncated table directory"); };
    for i in 0..nt {
        let r = 12 + i * 16;
        let off = u32(b, r + 8);
        let ln = u32(b, r + 12);
        if off > len(b) || ln > len(b) - off { fail "" + (path + ": table " + i as str + " runs past the file"); };
    };
    if find_table(b, 0x66766172) != none || find_table(b, 0x67766172) != none {
        fail "" + (path + ": variable-font tables (fvar/gvar) are not supported; instantiate the font first");
    };
    let head = try require_table(b, TAG_HEAD, "head", 54);
    let hhea = try require_table(b, TAG_HHEA, "hhea", 36);
    let maxp = try require_table(b, TAG_MAXP, "maxp", 32);
    if u32(b, maxp.off) != 0x00010000 { fail "" + (path + ": maxp is not TrueType version 1.0"); };
    let num = u16(b, maxp.off + 4);
    if num < 1 { fail "" + (path + ": font has no glyphs"); };
    let upem = u16(b, head.off + 18);
    if upem == 0 { fail "" + (path + ": unitsPerEm is zero"); };
    let lf = i16(b, head.off + 50);
    if lf != 0 && lf != 1 { fail "" + (path + ": unsupported indexToLocFormat " + lf as str); };
    let loca_long = lf == 1;
    let nhm = u16(b, hhea.off + 34);
    if nhm < 1 || nhm > num { fail "" + (path + ": invalid numberOfHMetrics " + nhm as str); };
    let hmtx_min = nhm * 4 + (num - nhm) * 2;
    let hmtx = try require_table(b, TAG_HMTX, "hmtx", hmtx_min);
    let loca_need = (num + 1) * (if loca_long { 4 } else { 2 });
    let loca = try require_table(b, TAG_LOCA, "loca", loca_need);
    let glyf = try require_table(b, TAG_GLYF, "glyf", 0);
    let prev = 0;
    for i in 0.. (num + 1) {
        let lo = loca_get(b, loca.off, loca_long, i);
        if i > 0 && lo < prev { fail "" + (path + ": loca offsets are not monotonic"); };
        if lo > glyf.len { fail "" + (path + ": loca offset runs past glyf"); };
        prev = lo;
    };
    let cmap = try require_table(b, TAG_CMAP, "cmap", 4);
    let cpick = try pick_cmap(b, cmap);
    let post = try require_table(b, TAG_POST, "post", 32);
    let os2_off = -1;
    let os2_len = 0;
    if let some(t) = find_table(b, TAG_OS2) {
        if t.len < 68 { fail "" + (path + ": OS/2 table is too short"); };
        os2_off = t.off;
        os2_len = t.len;
    };
    let name_off = -1;
    let name_len = 0;
    if let some(t) = find_table(b, TAG_NAME) {
        if t.len < 6 { fail "" + (path + ": name table is too short"); };
        name_off = t.off;
        name_len = t.len;
    };
    let gpos_off = -1;
    let gpos_len = 0;
    if let some(t) = find_table(b, TAG_GPOS) {
        gpos_off = t.off;
        gpos_len = t.len;
    };
    { value: {
            path: path,
            b: b,
            head: head.off,
            hhea: hhea.off,
            maxp: maxp.off,
            hmtx: hmtx.off,
            cmap: cmap.off,
            cmap_sub: cpick.sub,
            cmap_sub_end: cpick.end,
            cmap_fmt: cpick.fmt,
            loca: loca.off,
            glyf: glyf.off,
            glyf_len: glyf.len,
            name: name_off,
            name_len: name_len,
            post: post.off,
            os2: os2_off,
            os2_len: os2_len,
            gpos: gpos_off,
            gpos_len: gpos_len,
            num: num,
            nhm: nhm,
            upem: upem,
            loca_long: loca_long
        } }
};

// --------------------------------------------------------------- cmap ----

def collect_entries(f: Face, codes: [long]) -> [Entry] {
    let seen: { long => bool } = {};
    let out: [Entry] = [];
    for c in codes {
        if !seen.has(c) {
            seen[c] = true;
            let g = cmap_gid(f, c);
            if g > 0 && g < f.num { out += { code: c, gid: g }; };
        };
    };
    out.sorted((a, b) => a.code < b.code ? -1 : a.code > b.code ? 1 : 0)
};

// --------------------------------------------------------------- glyphs ----

def glyph_range(f: Face, gid: long) -> (long, long) {
    let s = loca_get(f.b, f.loca, f.loca_long, gid);
    let e = loca_get(f.b, f.loca, f.loca_long, gid + 1);
    (f.glyf + s, f.glyf + e)
};

def glyph_components(b: [byte], start: long, end: long) -> Result<[long], str> {
    let out: [long] = [];
    if start == end { return { value: out }; };
    if end - start < 10 { fail "" + ("truncated glyph header"); };
    let nc = i16(b, start);
    if nc >= 0 { return { value: out }; };
    if nc != -1 { fail "" + ("invalid numberOfContours " + nc as str); };
    let p = start + 10;
    while true {
        if p + 4 > end { fail "" + ("truncated composite glyph"); };
        let flags = u16(b, p);
        let comp = u16(b, p + 2);
        p += 4;
        out += comp;
        let args = if (flags & 0x0001) != 0 { 4 } else { 2 };
        let trans = if (flags & 0x0008) != 0 { 2 } else if (flags & 0x0040) != 0 { 4 } else if (flags & 0x0080) != 0 { 8 } else { 0 };
        if p + args + trans > end { fail "" + ("truncated composite glyph component"); };
        p += args + trans;
        if (flags & 0x0020) == 0 { break; };
    };
    { value: out }
};

def close_glyphs(f: Face, entries: [Entry]) -> Result<Selection, str> {
    let keep: [bool] = filled_bool(f.num, false);
    let queue: [long] = [];
    keep[0] = true;
    queue += 0;
    for e in entries {
        if e.gid < 0 || e.gid >= f.num { fail "" + (f.path + ": cmap glyph index out of range"); };
        if !keep[e.gid] {
            keep[e.gid] = true;
            queue += e.gid;
        };
    };
    let qi = 0;
    while qi < len(queue) {
        let gid = queue[qi];
        qi += 1;
        let (start, end) = glyph_range(f, gid);
        let comps = try glyph_components(f.b, start, end);
        for c in comps {
            if c < 0 || c >= f.num { fail "" + (f.path + ": composite glyph " + gid as str + " references missing glyph " + c as str); };
            if !keep[c] {
                keep[c] = true;
                queue += c;
            };
        };
    };
    let old: [long] = [];
    for gid in 0..f.num { if keep[gid] { old += gid; }; };
    let new_of: [long] = filled_long(f.num, -1);
    for i in 0..len(old) { new_of[old[i]] = i; };
    { value: { keep: keep, old: old, new_of: new_of } }
};

def subset_glyph(f: Face, gid: long, new_of: [long]) -> Result<[byte], str> {
    let b = f.b;
    let (start, end) = glyph_range(f, gid);
    let out: [byte] = [];
    if start == end { return { value: out }; };
    if end - start < 10 { fail "" + (f.path + ": glyph " + gid as str + " is truncated"); };
    let nc = i16(b, start);
    if nc < -1 { fail "" + (f.path + ": glyph " + gid as str + " has invalid contour count"); };
    out += b[start:start + 10];
    if nc >= 0 {
        let ep = start + 10;
        if ep + nc * 2 + 2 > end { fail "" + (f.path + ": simple glyph " + gid as str + " is truncated"); };
        let num_points = if nc > 0 { u16(b, ep + (nc - 1) * 2) + 1 } else { 0 };
        out += b[ep:ep + nc * 2];
        let ilen_pos = ep + nc * 2;
        let ilen = u16(b, ilen_pos);
        let p = ilen_pos + 2 + ilen;
        if p > end { fail "" + (f.path + ": glyph " + gid as str + " has truncated instructions"); };
        put_u16(out, 0);
        let q = p;
        let seen = 0;
        let flags: [long] = [];
        while seen < num_points {
            if q >= end { fail "" + (f.path + ": glyph " + gid as str + " has truncated flags"); };
            let fl = b[q] as long;
            q += 1;
            let rep = 0;
            if (fl & 0x08) != 0 {
                if q >= end { fail "" + (f.path + ": glyph " + gid as str + " has a truncated flag repeat"); };
                rep = b[q] as long;
                q += 1;
            };
            let total = rep + 1;
            if seen + total > num_points { fail "" + (f.path + ": glyph " + gid as str + " flag repeat exceeds point count"); };
            let logical = fl & ~0x08;
            for _k in 0..total { flags += logical; };
            seen += total;
        };
        let xs = filled_long(num_points, 0);
        let ys = filled_long(num_points, 0);
        let pos = q;
        let cx = 0;
        for i in 0..num_points {
            let fl = flags[i];
            if (fl & 0x02) != 0 {
                if pos >= end { fail "" + (f.path + ": glyph " + gid as str + " has truncated x coordinates"); };
                let dv = b[pos] as long;
                pos += 1;
                cx += if (fl & 0x10) != 0 { dv } else { -dv };
            } else if (fl & 0x10) == 0 {
                if pos + 2 > end { fail "" + (f.path + ": glyph " + gid as str + " has truncated x coordinates"); };
                cx += i16(b, pos);
                pos += 2;
            };
            xs[i] = cx;
        };
        let cy = 0;
        for i in 0..num_points {
            let fl = flags[i];
            if (fl & 0x04) != 0 {
                if pos >= end { fail "" + (f.path + ": glyph " + gid as str + " has truncated y coordinates"); };
                let dv = b[pos] as long;
                pos += 1;
                cy += if (fl & 0x20) != 0 { dv } else { -dv };
            } else if (fl & 0x20) == 0 {
                if pos + 2 > end { fail "" + (f.path + ": glyph " + gid as str + " has truncated y coordinates"); };
                cy += i16(b, pos);
                pos += 2;
            };
            ys[i] = cy;
        };
        let xmin = 0;
        let ymin = 0;
        let xmax = 0;
        let ymax = 0;
        if num_points > 0 {
            xmin = xs[0];
            xmax = xs[0];
            ymin = ys[0];
            ymax = ys[0];
            for i in 1..num_points {
                if xs[i] < xmin { xmin = xs[i]; };
                if xs[i] > xmax { xmax = xs[i]; };
                if ys[i] < ymin { ymin = ys[i]; };
                if ys[i] > ymax { ymax = ys[i]; };
            };
        };
        set_i16(out, 2, xmin);
        set_i16(out, 4, ymin);
        set_i16(out, 6, xmax);
        set_i16(out, 8, ymax);
        let overlap = if num_points > 0 { flags[0] & 0x40 } else { 0 };
        let newflags = filled_long(num_points, 0);
        let dxs = filled_long(num_points, 0);
        let dys = filled_long(num_points, 0);
        let px = 0;
        let py = 0;
        for i in 0..num_points {
            let dx = xs[i] - px;
            let dy = ys[i] - py;
            px = xs[i];
            py = ys[i];
            dxs[i] = dx;
            dys[i] = dy;
            let fnew = flags[i] & 0x01;
            if i == 0 && overlap != 0 { fnew |= overlap; };
            if dx == 0 { fnew |= 0x10; }
            else if dx >= -255 && dx <= 255 {
                fnew |= 0x02;
                if dx > 0 { fnew |= 0x10; };
            };
            if dy == 0 { fnew |= 0x20; }
            else if dy >= -255 && dy <= 255 {
                fnew |= 0x04;
                if dy > 0 { fnew |= 0x20; };
            };
            newflags[i] = fnew;
        };
        let fi = 0;
        while fi < num_points {
            let nf = newflags[fi];
            let run = 1;
            while fi + run < num_points && newflags[fi + run] == nf && run < 256 { run += 1; };
            if run >= 3 {
                out += (nf | 0x08) as byte;
                out += (run - 1) as byte;
            } else {
                for _k in 0..run { out += nf as byte; };
            };
            fi += run;
        };
        for i in 0..num_points {
            let dx = dxs[i];
            if dx != 0 {
                if dx >= -255 && dx <= 255 {
                    out += (if dx < 0 { -dx } else { dx }) as byte;
                } else {
                    put_i16(out, dx);
                };
            };
        };
        for i in 0..num_points {
            let dy = dys[i];
            if dy != 0 {
                if dy >= -255 && dy <= 255 {
                    out += (if dy < 0 { -dy } else { dy }) as byte;
                } else {
                    put_i16(out, dy);
                };
            };
        };
        { value: out }
    } else {
        let p = start + 10;
        while true {
            if p + 4 > end { fail "" + (f.path + ": composite glyph " + gid as str + " is truncated"); };
            let flags = u16(b, p);
            let comp = u16(b, p + 2);
            p += 4;
            if comp >= len(new_of) { fail "" + (f.path + ": composite glyph " + gid as str + " has an out-of-range component"); };
            let ng = new_of[comp];
            if ng < 0 { fail "" + (f.path + ": composite glyph " + gid as str + " has an unselected component"); };
            put_u16(out, flags & 0xfeff);
            put_u16(out, ng);
            let args = if (flags & 0x0001) != 0 { 4 } else { 2 };
            let trans = if (flags & 0x0008) != 0 { 2 } else if (flags & 0x0040) != 0 { 4 } else if (flags & 0x0080) != 0 { 8 } else { 0 };
            if p + args + trans > end { fail "" + (f.path + ": composite glyph " + gid as str + " is truncated"); };
            out += b[p:p + args + trans];
            p += args + trans;
            if (flags & 0x0020) == 0 { break; };
        };
        { value: out }
    }
};

def hmtx_metric(f: Face, gid: long) -> (long, long) {
    let b = f.b;
    if gid < f.nhm {
        (u16(b, f.hmtx + gid * 4), i16(b, f.hmtx + gid * 4 + 2))
    } else {
        (u16(b, f.hmtx + (f.nhm - 1) * 4), i16(b, f.hmtx + f.nhm * 4 + (gid - f.nhm) * 2))
    }
};

def points_of(infos: [GlyphInfo], gid: long, memo: [long]) -> long {
    if memo[gid] >= 0 { return memo[gid]; };
    let inf = infos[gid];
    if !inf.composite {
        let v = if inf.empty { 0 } else { inf.npoints };
        memo[gid] = v;
        v
    } else {
        memo[gid] = 0;
        let sum = 0;
        for c in inf.comp { sum += self(infos, c, memo); };
        memo[gid] = sum;
        sum
    }
};

def contours_of(infos: [GlyphInfo], gid: long, memo: [long]) -> long {
    if memo[gid] >= 0 { return memo[gid]; };
    let inf = infos[gid];
    if !inf.composite {
        let v = if inf.empty { 0 } else { inf.ncont };
        memo[gid] = v;
        v
    } else {
        memo[gid] = 0;
        let sum = 0;
        for c in inf.comp { sum += self(infos, c, memo); };
        memo[gid] = sum;
        sum
    }
};

def depth_of(infos: [GlyphInfo], gid: long, memo: [long]) -> long {
    if memo[gid] >= 0 { return memo[gid]; };
    let inf = infos[gid];
    let d = 0;
    if inf.composite {
        memo[gid] = 0;
        let deepest = 0;
        for c in inf.comp {
            let cd = self(infos, c, memo);
            if cd > deepest { deepest = cd; };
        };
        d = 1 + deepest;
    };
    memo[gid] = d;
    d
};

// ------------------------------------------------------------- helpers ----

def text_codes() -> [long] {
    let xs: [long] = [];
    for i in 0x20..0x7f { xs += i; };
    for i in 0xa0..0x180 { xs += i; };
    for i in 0x384..0x3cf { xs += i; };
    for i in 0x400..0x460 { xs += i; };
    xs += [
        0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2018, 0x2019, 0x201a,
        0x201c, 0x201d, 0x201e, 0x2020, 0x2021, 0x2022, 0x2026, 0x2030, 0x2032, 0x2033, 0x2039, 0x203a,
        0x20ac, 0x2116, 0x2122, 0x2190, 0x2191, 0x2192, 0x2193, 0x2194, 0x2195, 0x21b5, 0x21e7, 0x2202,
        0x2206, 0x220f, 0x2211, 0x2212, 0x221a, 0x221e, 0x222b, 0x2248, 0x2260, 0x2264, 0x2265, 0x2303,
        0x2318, 0x2325, 0x232b, 0x23ce, 0x25a0, 0x25b2, 0x25b6, 0x25bc, 0x25c0, 0x25cf, 0x25cb, 0x2605,
        0x2713, 0x2717, 0xfffd
    ];
    xs
};

def box_codes() -> [long] {
    let xs: [long] = [];
    for i in 0x2500..0x25a0 { xs += i; };
    xs
};

def kern_codes() -> [long] {
    let xs: [long] = [];
    for i in 0x21..0x7f { xs += i; };
    for i in 0xc0..0x100 { xs += i; };
    xs += [0x2013, 0x2014, 0x2018, 0x2019, 0x201c, 0x201d];
    xs
};

def icon_names() -> [str] {
    let sorted = sort.asc(ICONS);
    let out: [str] = [];
    for name in sorted {
        if out.length == 0 || out[out.length - 1] != name { out += name; };
    };
    out
};

// --------------------------------------------------------------- build ----

def build_cmap(entries: [Entry]) -> Result<[byte], str> {
    let es = entries.sorted((a, b) => a.code < b.code ? -1 : a.code > b.code ? 1 : 0);
    let n = len(es);
    for e in es {
        if e.code < 0 || e.code >= 0xffff { fail "" + ("codepoint " + e.code as str + " does not fit the output format 4 cmap"); };
    };
    let segs: [Segment] = [];
    let glyph_ids: [long] = [];
    let base = 0;
    while base < n {
        let lim = base + 1;
        while lim < n && es[lim].code == es[lim - 1].code + 1 { lim += 1; };
        let m = lim - base;
        // A segment costs 8 bytes plus 2 bytes per glyph in a glyphIdArray.
        // Choose the cheapest mix of delta and array segments for this run.
        let dp = filled_long(m + 1, 0);
        let kind = filled_long(m, 1);
        let stop = filled_long(m, 0);
        for step in 0..m {
            let i = m - 1 - step;
            let best = 1 << 60;
            let best_kind = 1;
            let best_end = i + 1;
            for k in 1.. (m - i + 1) {
                let cost = 8 + 2 * k + dp[i + k];
                if cost < best {
                    best = cost;
                    best_kind = 1;
                    best_end = i + k;
                };
            };
            let j = i;
            while j + 1 < m && es[base + j + 1].gid == es[base + j].gid + 1 { j += 1; };
            let cost = 8 + dp[j + 1];
            if cost < best {
                best = cost;
                best_kind = 0;
                best_end = j + 1;
            };
            dp[i] = best;
            kind[i] = best_kind;
            stop[i] = best_end;
        };
        let i = 0;
        while i < m {
            let j = stop[i];
            if kind[i] == 0 {
                let first = es[base + i];
                let last = es[base + j - 1];
                let delta = (first.gid - first.code) & 0xffff;
                segs += { start: first.code, end: last.code, delta: delta, array_pos: -1, array_len: 0 };
            } else {
                let pos = len(glyph_ids);
                for k in i..j { glyph_ids += es[base + k].gid; };
                segs += {
                    start: es[base + i].code,
                    end: es[base + j - 1].code,
                    delta: 0,
                    array_pos: pos,
                    array_len: j - i
                };
            };
            i = j;
        };
        base = lim;
    };
    segs += { start: 0xffff, end: 0xffff, delta: 1, array_pos: -1, array_len: 0 };
    let sc = len(segs);
    let segx2 = sc * 2;
    let sub_len = 16 + sc * 8 + len(glyph_ids) * 2;
    if sub_len > 65535 { fail "" + ("cmap format 4 subtable is too large"); };
    let entry = 0;
    while (1 << (entry + 1)) <= sc { entry += 1; };
    let search_range = (1 << entry) * 2;
    let range_shift = segx2 - search_range;
    let sub: [byte] = [];
    put_u16(sub, 4);
    put_u16(sub, sub_len);
    put_u16(sub, 0);
    put_u16(sub, segx2);
    put_u16(sub, search_range);
    put_u16(sub, entry);
    put_u16(sub, range_shift);
    for s in segs { put_u16(sub, s.end); };
    put_u16(sub, 0);
    for s in segs { put_u16(sub, s.start); };
    for s in segs { put_u16(sub, s.delta); };
    for i in 0..sc {
        let s = segs[i];
        let ro = if s.array_len > 0 { (sc - i) * 2 + s.array_pos * 2 } else { 0 };
        put_u16(sub, ro);
    };
    for g in glyph_ids { put_u16(sub, g); };
    let out: [byte] = [];
    put_u16(out, 0);
    put_u16(out, 2);
    put_u16(out, 0);
    put_u16(out, 3);
    put_u32(out, 20);
    put_u16(out, 3);
    put_u16(out, 1);
    put_u32(out, 20);
    out += sub;
    { value: out }
};

def build_name(f: Face, allowed: [long]) -> Result<[byte], str> {
    let recs: [NameRec] = [];
    if f.name >= 0 {
        let b = f.b;
        let base = f.name;
        if f.name_len < 6 { fail "" + (f.path + ": name table is truncated"); };
        let count = u16(b, base + 2);
        let soff = u16(b, base + 4);
        if 6 + count * 12 > f.name_len { fail "" + (f.path + ": name record list runs past the table"); };
        if soff > f.name_len { fail "" + (f.path + ": name string storage starts past the table"); };
        for i in 0..count {
            let r = base + 6 + i * 12;
            let platform = u16(b, r);
            let enc = u16(b, r + 2);
            let lang = u16(b, r + 4);
            let nid = u16(b, r + 6);
            let ln = u16(b, r + 8);
            let off = u16(b, r + 10);
            let ok_id = false;
            for a in allowed { if nid == a { ok_id = true; }; };
            let ok_platform = (platform == 0 && lang == 0) || (platform == 3 && lang == 0x409);
            if ok_id && ok_platform {
                let start = base + soff + off;
                if start < base || start + ln > base + f.name_len { fail "" + (f.path + ": name string runs past the table"); };
                recs += { platform: platform, enc: enc, lang: lang, nid: nid, data: b[start:start + ln] };
            };
        };
    };
    let nr = len(recs);
    let soff = 6 + nr * 12;
    let out: [byte] = [];
    put_u16(out, 0);
    put_u16(out, nr);
    put_u16(out, soff);
    let sp = 0;
    for r in recs {
        put_u16(out, r.platform);
        put_u16(out, r.enc);
        put_u16(out, r.lang);
        put_u16(out, r.nid);
        put_u16(out, len(r.data));
        put_u16(out, sp);
        sp += len(r.data);
    };
    for r in recs { out += r.data; };
    { value: out }
};

def build_hmtx(advances: [long], lsbs: [long]) -> ByteTable {
    let n = len(advances);
    let nhm = n;
    while nhm > 1 && advances[nhm - 1] == advances[nhm - 2] { nhm -= 1; };
    let out: [byte] = [];
    for i in 0..nhm {
        put_u16(out, advances[i]);
        put_i16(out, lsbs[i]);
    };
    for i in nhm..n { put_i16(out, lsbs[i]); };
    { data: out, count: nhm }
};

// --------------------------------------------------------------- GPOS ----

def value_record_size(vf: long) -> long {
    let n = 0;
    for i in 0..8 { if (vf & (1 << i)) != 0 { n += 1; }; };
    n * 2
};

def value_xadvance(b: [byte], rec: long, vf: long) -> long {
    if (vf & 0x0004) == 0 { return 0; };
    let before = 0;
    if (vf & 0x0001) != 0 { before += 2; };
    if (vf & 0x0002) != 0 { before += 2; };
    i16(b, rec + before)
};

def coverage_glyphs(b: [byte], cov: long, low: long, limit: long) -> Result<[long], str> {
    let out: [long] = [];
    if cov < low || cov + 4 > limit { fail "" + ("GPOS coverage offset is out of range"); };
    let fmt = u16(b, cov);
    if fmt == 1 {
        let count = u16(b, cov + 2);
        if cov + 4 + count * 2 > limit { fail "" + ("GPOS coverage format 1 is truncated"); };
        for i in 0..count { out += u16(b, cov + 4 + i * 2); };
    } else if fmt == 2 {
        let count = u16(b, cov + 2);
        if cov + 4 + count * 6 > limit { fail "" + ("GPOS coverage format 2 is truncated"); };
        for i in 0..count {
            let r = cov + 4 + i * 6;
            let start = u16(b, r);
            let end = u16(b, r + 2);
            if end < start { fail "" + ("GPOS coverage range is reversed"); };
            for g in start.. (end + 1) { out += g; };
        };
    } else {
        fail "" + ("unsupported GPOS coverage format " + fmt as str);
    };
    { value: out }
};

def load_classdef(b: [byte], cd: long, low: long, limit: long, num: long, dest: [long]) -> Result<void, str> {
    if cd < low || cd + 4 > limit { fail "" + ("GPOS ClassDef offset is out of range"); };
    let fmt = u16(b, cd);
    if fmt == 1 {
        let start = u16(b, cd + 2);
        let count = u16(b, cd + 4);
        if cd + 6 + count * 2 > limit { fail "" + ("GPOS ClassDef format 1 is truncated"); };
        for i in 0..count {
            let g = start + i;
            if g < num { dest[g] = u16(b, cd + 6 + i * 2); };
        };
    } else if fmt == 2 {
        let count = u16(b, cd + 2);
        if cd + 4 + count * 6 > limit { fail "" + ("GPOS ClassDef format 2 is truncated"); };
        for i in 0..count {
            let r = cd + 4 + i * 6;
            let start = u16(b, r);
            let end = u16(b, r + 2);
            let cls = u16(b, r + 4);
            if end < start || end >= num { fail "" + ("GPOS ClassDef range is out of bounds"); };
            for g in start.. (end + 1) { dest[g] = cls; };
        };
    } else {
        fail "" + ("unsupported GPOS ClassDef format " + fmt as str);
    };
    return;
};

def flat_kerning(f: Face, codes: [long]) -> Result<{ long => long }, str> {
    let out: { long => long } = {};
    if f.gpos < 0 { return { value: out }; };
    let b = f.b;
    let gpos = f.gpos;
    let limit = gpos + f.gpos_len;
    if limit - gpos < 10 { fail "" + (f.path + ": GPOS table is truncated"); };
    if u16(b, gpos) != 1 { fail "" + (f.path + ": unsupported GPOS version " + u16(b, gpos) as str); };
    let in_names: [bool] = filled_bool(f.num, false);
    let name_gids: [long] = [];
    let seen_codes: { long => bool } = {};
    for cp in codes {
        if !seen_codes.has(cp) {
            seen_codes[cp] = true;
            let g = cmap_gid(f, cp);
            if g > 0 && g < f.num && !in_names[g] {
                in_names[g] = true;
                name_gids += g;
            };
        };
    };
    if len(name_gids) == 0 { return { value: out }; };
    let feat_rel = u16(b, gpos + 6);
    let lookup_rel = u16(b, gpos + 8);
    if feat_rel == 0 || lookup_rel == 0 { return { value: out }; };
    let fl = gpos + feat_rel;
    let ll = gpos + lookup_rel;
    if fl < gpos || fl + 2 > limit { fail "" + (f.path + ": GPOS FeatureList offset is out of range"); };
    if ll < gpos || ll + 2 > limit { fail "" + (f.path + ": GPOS LookupList offset is out of range"); };
    let fcount = u16(b, fl);
    if fl + 2 + fcount * 6 > limit { fail "" + (f.path + ": GPOS FeatureList is truncated"); };
    let wanted: { long => bool } = {};
    for i in 0..fcount {
        let rec = fl + 2 + i * 6;
        if u32(b, rec) == TAG_KERN {
            let ft = fl + u16(b, rec + 4);
            if ft < gpos || ft + 4 > limit { fail "" + (f.path + ": GPOS feature offset is out of range"); };
            let count = u16(b, ft + 2);
            if ft + 4 + count * 2 > limit { fail "" + (f.path + ": GPOS feature table is truncated"); };
            for j in 0..count { wanted[u16(b, ft + 4 + j * 2)] = true; };
        };
    };
    let wanted_list: [long] = [];
    for k in wanted { wanted_list += k; };
    let lookups = sort.asc(wanted_list);
    let lookup_count = u16(b, ll);
    if ll + 2 + lookup_count * 2 > limit { fail "" + (f.path + ": GPOS LookupList is truncated"); };
    for li in lookups {
        if li >= lookup_count { fail "" + (f.path + ": GPOS lookup index is out of range"); };
        let lookup = ll + u16(b, ll + 2 + li * 2);
        if lookup < gpos || lookup + 6 > limit { fail "" + (f.path + ": GPOS Lookup offset is out of range"); };
        let lookup_type = u16(b, lookup);
        let sub_count = u16(b, lookup + 4);
        if lookup + 6 + sub_count * 2 > limit { fail "" + (f.path + ": GPOS lookup subtable list is truncated"); };
        for si in 0..sub_count {
            let sub = lookup + u16(b, lookup + 6 + si * 2);
            let sub_type = lookup_type;
            if sub_type == 9 {
                if sub < gpos || sub + 8 > limit { fail "" + (f.path + ": GPOS Extension subtable is out of range"); };
                if u16(b, sub) != 1 { fail "" + (f.path + ": unsupported GPOS Extension format"); };
                sub_type = u16(b, sub + 2);
                let ext_off = u32(b, sub + 4);
                if ext_off > limit - sub { fail "" + (f.path + ": GPOS Extension offset is out of range"); };
                sub = sub + ext_off;
            };
            if sub_type != 2 { continue; };
            if sub < gpos || sub + 10 > limit { fail "" + (f.path + ": GPOS PairPos subtable is out of range"); };
            let fmt = u16(b, sub);
            let cov_off = u16(b, sub + 2);
            let vf1 = u16(b, sub + 4);
            let vf2 = u16(b, sub + 6);
            let vs1 = value_record_size(vf1);
            let vs2 = value_record_size(vf2);
            let cov = sub + cov_off;
            let cover = try coverage_glyphs(b, cov, gpos, limit);
            if fmt == 1 {
                let pair_set_count = u16(b, sub + 8);
                if sub + 10 + pair_set_count * 2 > limit { fail "" + (f.path + ": GPOS PairPos format 1 is truncated"); };
                let rec_size = 2 + vs1 + vs2;
                for ci in 0..len(cover) {
                    let g = cover[ci];
                    if g >= f.num || !in_names[g] { continue; };
                    if ci >= pair_set_count { fail "" + (f.path + ": GPOS PairPos coverage exceeds PairSetCount"); };
                    let ps = sub + u16(b, sub + 10 + ci * 2);
                    if ps < gpos || ps + 2 > limit { fail "" + (f.path + ": GPOS PairSet offset is out of range"); };
                    let pcount = u16(b, ps);
                    if ps + 2 + pcount * rec_size > limit { fail "" + (f.path + ": GPOS PairSet is truncated"); };
                    if vf1 == 0 { continue; };
                    for k in 0..pcount {
                        let rec = ps + 2 + k * rec_size;
                        let h = u16(b, rec);
                        if h < f.num && in_names[h] {
                            let xadv = value_xadvance(b, rec + 2, vf1);
                            let key = (g << 16) | h;
                            if out[key] == none { out[key] = xadv; };
                        };
                    };
                };
            } else if fmt == 2 {
                if sub + 16 > limit { fail "" + (f.path + ": GPOS PairPos format 2 is truncated"); };
                let c1_off = u16(b, sub + 8);
                let c2_off = u16(b, sub + 10);
                let c1_count = u16(b, sub + 12);
                let c2_count = u16(b, sub + 14);
                let class_size = vs1 + vs2;
                let rows_off = sub + 16;
                if c1_count == 0 || c2_count == 0 { continue; };
                if class_size > 0 && (c1_count * c2_count > (limit - rows_off) / class_size) {
                    fail "" + (f.path + ": GPOS PairPos class matrix is truncated");
                };
                let c1: [long] = filled_long(f.num, 0);
                let c2: [long] = filled_long(f.num, 0);
                try load_classdef(b, sub + c1_off, gpos, limit, f.num, c1);
                try load_classdef(b, sub + c2_off, gpos, limit, f.num, c2);
                if vf1 == 0 { continue; };
                for g in cover {
                    if g >= f.num || !in_names[g] { continue; };
                    let r1 = c1[g];
                    if r1 >= c1_count { fail "" + (f.path + ": GPOS Class1 value is out of range"); };
                    for h in name_gids {
                        let r2 = c2[h];
                        if r2 >= c2_count { fail "" + (f.path + ": GPOS Class2 value is out of range"); };
                        let rec = rows_off + (r1 * c2_count + r2) * class_size;
                        let xadv = value_xadvance(b, rec, vf1);
                        let key = (g << 16) | h;
                        if out[key] == none { out[key] = xadv; };
                    };
                };
            } else {
                fail "" + (f.path + ": unsupported GPOS PairPos format " + fmt as str);
            };
        };
    };
    let kept: { long => long } = {};
    for key, val in out {
        let a = if val < 0 { -val } else { val };
        if a * 140 >= f.upem { kept[key] = val; };
    };
    { value: kept }
};

// --------------------------------------------------------------- tables ----

def build_kern(f: Face, sel: Selection, old_pairs: { long => long }) -> Result<ByteTable, str> {
    let rows: [KernRow] = [];
    for key, val in old_pairs {
        let ol = (key >> 16) & 0xffff;
        let or = key & 0xffff;
        if ol >= f.num || or >= f.num { continue; };
        let nl = sel.new_of[ol];
        let nr = sel.new_of[or];
        if nl >= 0 && nr >= 0 {
            rows += { key: (nl << 16) | nr, left: nl, right: nr, val: val };
        };
    };
    if len(rows) == 0 { return { value: { data: [], count: 0 } }; };
    let sorted_rows = rows.sorted((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0);
    let n = len(sorted_rows);
    let sub_len = 14 + n * 6;
    if sub_len > 65535 { fail "" + (f.path + ": too many kerning pairs for one kern subtable (" + n as str + ")"); };
    let entry = 0;
    while ((1 << (entry + 1)) <= n) { entry += 1; };
    let search_range = (1 << entry) * 6;
    let range_shift = n * 6 - search_range;
    let out: [byte] = [];
    put_u16(out, 0);
    put_u16(out, 1);
    put_u16(out, 0);
    put_u16(out, sub_len);
    put_u16(out, 1);
    put_u16(out, n);
    put_u16(out, search_range);
    put_u16(out, entry);
    put_u16(out, range_shift);
    for r in sorted_rows {
        put_u16(out, r.left);
        put_u16(out, r.right);
        put_i16(out, r.val);
    };
    { value: { data: out, count: n } }
};

def table_checksum(data: [byte]) -> long {
    let sum = 0;
    let i = 0;
    let n = len(data);
    while i + 4 <= n {
        let w = (data[i] as long) << 24 | (data[i + 1] as long) << 16 | (data[i + 2] as long) << 8 | (data[i + 3] as long);
        sum = (sum + w) & 0xffffffff;
        i += 4;
    };
    if i < n {
        let w = 0;
        for j in 0..4 {
            if i + j < n { w = (w << 8) | (data[i + j] as long); } else { w = w << 8; };
        };
        sum = (sum + w) & 0xffffffff;
    };
    sum
};

def assemble_font(tables: [OutTable]) -> [byte] {
    let sorted = tables.sorted((a, b) => a.tag < b.tag ? -1 : a.tag > b.tag ? 1 : 0);
    let nt = len(sorted);
    let entry = 0;
    while ((1 << (entry + 1)) <= nt) { entry += 1; };
    let search_range = (1 << entry) * 16;
    let range_shift = nt * 16 - search_range;
    let offsets: [long] = [];
    let sums: [long] = [];
    let off = 12 + nt * 16;
    for t in sorted {
        offsets += off;
        sums += table_checksum(t.data);
        off += ((len(t.data) + 3) / 4) * 4;
    };
    let out: [byte] = [];
    put_u32(out, 0x00010000);
    put_u16(out, nt);
    put_u16(out, search_range);
    put_u16(out, entry);
    put_u16(out, range_shift);
    for i in 0..nt {
        let t = sorted[i];
        put_u32(out, t.tag);
        put_u32(out, sums[i]);
        put_u32(out, offsets[i]);
        put_u32(out, len(t.data));
    };
    for i in 0..nt {
        let t = sorted[i];
        out += t.data;
        while len(out) % 4 != 0 { out += 0; };
    };
    let sum = table_checksum(out);
    let adj = (0xb1b0afba - sum) & 0xffffffff;
    let head_at = -1;
    for i in 0..nt { if sorted[i].tag == TAG_HEAD { head_at = offsets[i]; }; };
    if head_at >= 0 {
        out[head_at + 8] = ((adj >> 24) & 255) as byte;
        out[head_at + 9] = ((adj >> 16) & 255) as byte;
        out[head_at + 10] = ((adj >> 8) & 255) as byte;
        out[head_at + 11] = (adj & 255) as byte;
    };
    out
};

// -------------------------------------------------------------- build ----

def build_font(f: Face, entries: [Entry], allowed_names: [long], kerning: { long => long }) -> Result<BuiltFont, str> {
    let sel = try close_glyphs(f, entries);
    let n = len(sel.old);
    let b = f.b;
    let mapped: [Entry] = [];
    for e in entries {
        let ng = sel.new_of[e.gid];
        if ng < 0 { fail "" + (f.path + ": mapped glyph was not selected"); };
        mapped += { code: e.code, gid: ng };
    };
    let out_entries = mapped.sorted((a, b) => a.code < b.code ? -1 : a.code > b.code ? 1 : 0);
    let glyf_data: [byte] = [];
    let offsets: [long] = [];
    let infos: [GlyphInfo] = [];
    let advances: [long] = [];
    let lsbs: [long] = [];
    for new_gid in 0..n {
        offsets += len(glyf_data);
        let old_gid = sel.old[new_gid];
        let gb = try subset_glyph(f, old_gid, sel.new_of);
        if len(gb) == 0 {
            infos += { empty: true, composite: false, ncont: 0, npoints: 0, xmin: 0, ymin: 0, xmax: 0, ymax: 0, comp: [] };
        } else {
            let nc = i16(gb, 0);
            let xmin = i16(gb, 2);
            let ymin = i16(gb, 4);
            let xmax = i16(gb, 6);
            let ymax = i16(gb, 8);
            if nc == -1 {
                let comps = try glyph_components(gb, 0, len(gb));
                infos += { empty: false, composite: true, ncont: 0, npoints: 0, xmin: xmin, ymin: ymin, xmax: xmax, ymax: ymax, comp: comps };
            } else {
                let npoints = if nc > 0 { u16(gb, 10 + (nc - 1) * 2) + 1 } else { 0 };
                infos += { empty: false, composite: false, ncont: nc, npoints: npoints, xmin: xmin, ymin: ymin, xmax: xmax, ymax: ymax, comp: [] };
            };
        };
        glyf_data += gb;
        if len(glyf_data) % 2 != 0 { glyf_data += 0; };
        let (aw, lsb) = hmtx_metric(f, old_gid);
        advances += aw;
        lsbs += lsb;
    };
    offsets += len(glyf_data);
    let last_off = offsets[len(offsets) - 1];
    let short_loca = last_off <= 131070;
    let loca_data: [byte] = [];
    for off in offsets {
        if short_loca { put_u16(loca_data, off / 2); } else { put_u32(loca_data, off); };
    };

    let max_points = 0;
    let max_contours = 0;
    let max_comp_points = 0;
    let max_comp_contours = 0;
    let max_comp_elements = 0;
    let max_depth = 0;
    let memo_p: [long] = filled_long(n, -1);
    let memo_c: [long] = filled_long(n, -1);
    let memo_d: [long] = filled_long(n, -1);
    for gid in 0..n {
        let inf = infos[gid];
        if inf.composite {
            if len(inf.comp) > max_comp_elements { max_comp_elements = len(inf.comp); };
            let p = points_of(infos, gid, memo_p);
            if p > max_comp_points { max_comp_points = p; };
            let c = contours_of(infos, gid, memo_c);
            if c > max_comp_contours { max_comp_contours = c; };
            let d = depth_of(infos, gid, memo_d);
            if d > max_depth { max_depth = d; };
        } else if !inf.empty {
            if inf.npoints > max_points { max_points = inf.npoints; };
            if inf.ncont > max_contours { max_contours = inf.ncont; };
        };
    };

    let have_bounds = false;
    let gxmin = 0;
    let gymin = 0;
    let gxmax = 0;
    let gymax = 0;
    for g in infos {
        if !g.empty {
            if !have_bounds {
                have_bounds = true;
                gxmin = g.xmin;
                gymin = g.ymin;
                gxmax = g.xmax;
                gymax = g.ymax;
            } else {
                if g.xmin < gxmin { gxmin = g.xmin; };
                if g.ymin < gymin { gymin = g.ymin; };
                if g.xmax > gxmax { gxmax = g.xmax; };
                if g.ymax > gymax { gymax = g.ymax; };
            };
        };
    };

    let advance_max = 0;
    for aw in advances { if aw > advance_max { advance_max = aw; }; };
    let have_metrics = false;
    let min_lsb = 0;
    let min_rsb = 0;
    let max_extent = 0;
    for i in 0..n {
        let g = infos[i];
        if !g.empty {
            let lsb = lsbs[i];
            let aw = advances[i];
            let width = g.xmax - g.xmin;
            let rsb = aw - lsb - width;
            let ext = lsb + width;
            if !have_metrics {
                have_metrics = true;
                min_lsb = lsb;
                min_rsb = rsb;
                max_extent = ext;
            } else {
                if lsb < min_lsb { min_lsb = lsb; };
                if rsb < min_rsb { min_rsb = rsb; };
                if ext > max_extent { max_extent = ext; };
            };
        };
    };
    let hm = build_hmtx(advances, lsbs);

    let head_data: [byte] = [];
    head_data += b[f.head:f.head + 54];
    set_u16(head_data, 8, 0);
    set_u16(head_data, 10, 0);
    set_i16(head_data, 36, gxmin);
    set_i16(head_data, 38, gymin);
    set_i16(head_data, 40, gxmax);
    set_i16(head_data, 42, gymax);
    set_i16(head_data, 50, if short_loca { 0 } else { 1 });

    let hhea_data: [byte] = [];
    hhea_data += b[f.hhea:f.hhea + 36];
    set_u16(hhea_data, 10, advance_max);
    set_i16(hhea_data, 12, min_lsb);
    set_i16(hhea_data, 14, min_rsb);
    set_i16(hhea_data, 16, max_extent);
    set_u16(hhea_data, 34, hm.count);

    let maxp_data: [byte] = [];
    maxp_data += b[f.maxp:f.maxp + 32];
    set_u16(maxp_data, 4, n);
    set_u16(maxp_data, 6, max_points);
    set_u16(maxp_data, 8, max_contours);
    set_u16(maxp_data, 10, max_comp_points);
    set_u16(maxp_data, 12, max_comp_contours);
    set_u16(maxp_data, 14, 1);
    set_u16(maxp_data, 16, 0);
    set_u16(maxp_data, 18, 0);
    set_u16(maxp_data, 20, 0);
    set_u16(maxp_data, 22, 0);
    set_u16(maxp_data, 24, 0);
    set_u16(maxp_data, 26, 0);
    set_u16(maxp_data, 28, max_comp_elements);
    set_u16(maxp_data, 30, max_depth);

    let post_data: [byte] = [];
    post_data += b[f.post:f.post + 32];
    set_u16(post_data, 0, 0x0003);
    set_u16(post_data, 2, 0);

    let cmap_data = try build_cmap(out_entries);
    let name_data = try build_name(f, allowed_names);
    let kern = try build_kern(f, sel, kerning);

    let tables: [OutTable] = [
        { tag: TAG_HEAD, data: head_data },
        { tag: TAG_HHEA, data: hhea_data },
        { tag: TAG_MAXP, data: maxp_data },
        { tag: TAG_HMTX, data: hm.data },
        { tag: TAG_CMAP, data: cmap_data },
        { tag: TAG_LOCA, data: loca_data },
        { tag: TAG_GLYF, data: glyf_data },
        { tag: TAG_NAME, data: name_data },
        { tag: TAG_POST, data: post_data }
    ];
    if f.os2 >= 0 {
        let os2_data: [byte] = [];
        os2_data += b[f.os2:f.os2 + f.os2_len];
        let first_cp = if len(out_entries) > 0 { out_entries[0].code } else { 0 };
        let last_cp = if len(out_entries) > 0 { out_entries[len(out_entries) - 1].code } else { 0 };
        if first_cp > 0xffff { first_cp = 0xffff; };
        if last_cp > 0xffff { last_cp = 0xffff; };
        set_u16(os2_data, 64, first_cp);
        set_u16(os2_data, 66, last_cp);
        tables += { tag: TAG_OS2, data: os2_data };
    };
    if kern.count > 0 { tables += { tag: TAG_KERN, data: kern.data }; };
    let bytes = assemble_font(tables);
    { value: { data: bytes, glyphs: n, pairs: kern.count, size: len(bytes) } }
};

// --------------------------------------------------------------- icons ----

def build_lucide(f: Face, cp_path: str) -> Result<IconsBuilt, str> {
    let text: str = "";
    match fs.read_text(cp_path, JSON_LIMIT) {
        { value: s } => { text = s; },
        { error: e } => { fail "" + (cp_path + ": " + e.operation + " failed (" + e.code as str + ")"); }
    };
    let doc: json.Val = json.nul();
    match json.parse(text, JSON_LIMIT) {
        { value: v } => { doc = v; },
        { error: e } => { fail "" + (cp_path + ": invalid JSON at " + e.start as str + ": " + e.message); }
    };
    if json.as_obj(doc) == none { fail "" + (cp_path + ": expected a JSON object of icon names to codepoints"); };
    let all = icon_names();
    let have: [str] = [];
    let gids: [long] = [];
    let missing: [str] = [];
    for name in all {
        let entry = json.field(doc, name);
        if entry == none {
            missing += name;
        } else {
            let num = json.as_long(entry!);
            if num == none { fail "" + (cp_path + ": icon '" + name + "' has a non-integer codepoint"); };
            let cp = num!;
            if cp < 0 || cp > 0x10ffff { fail "" + (cp_path + ": icon '" + name + "' has an invalid codepoint " + cp as str); };
            let gid = cmap_gid(f, cp);
            if gid <= 0 || gid >= f.num {
                fail "" + (cp_path + ": icon '" + name + "' codepoint " + cp as str + " is missing from " + f.path);
            };
            have += name;
            gids += gid;
        };
    };
    let entries: [Entry] = [];
    for i in 0..len(have) { entries += { code: 0xe000 + i, gid: gids[i] }; };
    let no_kern: { long => long } = {};
    let built = try build_font(f, entries, [0, 1, 13], no_kern);
    { value: { built: built, have: have, missing: missing } }
};

// ------------------------------------------------------------------ CLI ----

def default_out_dir(script: str) -> Result<str, str> {
    let cwd: str = "";
    match env.cwd() {
        { value: d } => { cwd = d; },
        { error: e } => { fail "" + ("cannot determine current directory (" + e.operation + " " + e.code as str + ")"); }
    };
    let abs = if script.starts_with("/") { script } else { path.join(cwd, script) };
    let here = path.dirname(abs);
    let src = path.join(path.join(here, ".."), "..");
    { value: path.join(src, "y/std/ui/assets") }
};

def ensure_dir(dir: str) -> Result<void, str> {
    if fs.is_dir(dir) { return; };
    match fs.make_dirs(dir) {
        Ok<void> => {},
        { error: e } => { fail "" + ("cannot create " + dir + ": " + e.operation + " (" + e.code as str + ")"); }
    };
    return;
};

def write_bytes(path: str, data: [byte]) -> Result<void, str> {
    match fs.write(path, data) {
        { value: _ } => {},
        { error: e } => { fail "" + (path + ": " + e.operation + " failed (" + e.code as str + ")"); }
    };
    return;
};

def write_text(path: str, text: str) -> Result<void, str> {
    match fs.write_text(path, text) {
        { value: _ } => {},
        { error: e } => { fail "" + (path + ": " + e.operation + " failed (" + e.code as str + ")"); }
    };
    return;
};

def report_font(name: str, b: BuiltFont) -> void {
    println(name.pad_right(24), " ", (b.size as str).pad_left(7), " bytes ", b.glyphs, " glyphs ", b.pairs, " pairs");
};

def report_icons(name: str, count: long, size: long) -> void {
    println(name.pad_right(24), " ", (size as str).pad_left(7), " bytes ", count, " icons");
};

def text_face(file: str, codes: [long], pairs: [long]) -> Result<BuiltFont, str> {
    let f = try load_face(file);
    let entries = collect_entries(f, codes);
    let kp = try flat_kerning(f, pairs);
    build_font(f, entries, [0, 1, 2, 13, 14], kp)
}

def run(args: [str]) -> Result<void, str> {
    if args[1] == "--text" {
        if args.length != 4 { fail USAGE; }
        let built = try text_face(args[2], text_codes(), kern_codes());
        try write_bytes(args[3], built.data);
        report_font(args[3], built);
        return;
    }
    let inter_dir = args[1];
    let mono_path = args[2];
    let lucide_path = args[3];
    let cp_path = args[4];
    let dest = if len(args) == 6 { args[5] } else { try default_out_dir(args[0]) };

    let text = text_codes();
    let text_kern_codes = kern_codes();
    let inter_fonts: [BuiltFile] = [];
    for weight in ["Regular", "Medium", "SemiBold"] {
        let filename = "Inter-" + weight + ".ttf";
        let built = try text_face(path.join(inter_dir, filename), text, text_kern_codes);
        inter_fonts += { filename: filename, built: built };
    };

    let mono_f = try load_face(mono_path);
    let mono_entries = collect_entries(mono_f, text + box_codes());
    let no_kern: { long => long } = {};
    let mono_built = try build_font(mono_f, mono_entries, [0, 1, 2, 13, 14], no_kern);

    let lucide_f = try load_face(lucide_path);
    let icons_built = try build_lucide(lucide_f, cp_path);

    try ensure_dir(dest);
    for it in inter_fonts { try write_bytes(path.join(dest, it.filename), it.built.data); };
    try write_bytes(path.join(dest, "Mono-Regular.ttf"), mono_built.data);
    try write_bytes(path.join(dest, "Lucide.ttf"), icons_built.built.data);
    let icons_text = "";
    for name in icons_built.have { icons_text += name + "\n"; };
    try write_text(path.join(dest, "icons.txt"), icons_text);

    for it in inter_fonts { report_font(it.filename, it.built); };
    report_font("Mono-Regular.ttf", mono_built);
    if len(icons_built.missing) > 0 {
        println("not in this Lucide: ", join(icons_built.missing, " "));
    };
    report_icons("Lucide.ttf", len(icons_built.have), icons_built.built.size);
    return;
};

let args = argv();
if len(args) == 2 && (args[1] == "-h" || args[1] == "--help") {
    println(USAGE);
    exit(0);
};
if len(args) != 5 && len(args) != 6 && !(len(args) == 4 && args[1] == "--text") {
    eprintln(USAGE);
    exit(1);
};
match run(args) {
    Ok<void> => {},
    { error: e } => {
        eprintln("mkfonts: ", e);
        exit(1);
    }
};
