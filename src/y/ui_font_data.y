// Private std.ui embeds only. mkfonts.y produces ordinary sfnt files; here
// we store kerning classes, advances and directly traceable outline deltas
// for ui_font.y. A face outside this subset stays on the original sfnt path.
import std.struct;

export { ui_font_data };

type UiClasses = { ids: [byte], count: long };

// Keys are complete sequences of (other glyph, adjustment), not hashes.
// Sorted input gives both axes a canonical order, including empty rows.
def ui_classes(rows: [[byte]]) -> UiClasses {
    // The C seed's map keys cannot contain NULs. There are at most 256
    // classes, so a bounded search over byte strings suffices.
    let classes: [str] = [];
    let ids: [byte] = [];
    for row in rows {
        let key = from_bytes(row);
        let id = classes.index(key);
        if id < 0 {
            id = len(classes);
            if id == 256 { return { ids: [], count: 0 } }
            classes += key
        }
        ids += id as byte
    }
    { ids: ids, count: len(classes) }
}

def ui_class_kern(b: [byte], k: long, size: long, glyphs: long) -> [byte] {
    // mkfonts emits one horizontal format-0 subtable. Never narrow an
    // adjustment: each matrix cell indexes a palette of signed 16-bit values.
    if size < 18 || struct.be32(b, k) != 1 || struct.be16(b, k + 4) != 0 { return [] }
    if struct.be16(b, k + 6) != size - 4 || struct.be16(b, k + 8) != 1 { return [] }
    let pairs = struct.be16(b, k + 10);
    if size != 18 + pairs * 6 || pairs == 0 || glyphs <= 0 || glyphs * 2 >= size { return [] }
    let left: [[byte]] = [];
    let right: [[byte]] = [];
    for i in 0..glyphs { left += b""; right += b"" }
    let prev = -1;
    for i in 0..pairs {
        let p = k + 18 + i * 6;
        let a = struct.be16(b, p);
        let z = struct.be16(b, p + 2);
        let key = (a << 16) | z;
        if a >= glyphs || z >= glyphs || key <= prev { return [] }
        prev = key;
        struct.put_be32(left[a], struct.be32(b, p + 2))
        struct.put_be32(right[z], (a << 16) | struct.be16(b, p + 4))
    }
    let rows = ui_classes(left);
    let cols = ui_classes(right);
    if !rows.count || !cols.count { return [] }
    let cells = struct.zeros(rows.count * cols.count);
    let values: { long => long } = {};
    let palette = struct.u16be(0);
    values[0] = 0;
    for i in 0..pairs {
        let p = k + 18 + i * 6;
        let row: long = rows.ids[struct.be16(b, p)];
        let col: long = cols.ids[struct.be16(b, p + 2)];
        let value = struct.be16(b, p + 4);
        if !(value in values) {
            if len(values) == 256 { return [] }
            values[value] = len(values)
            palette += struct.u16be(value)
        }
        cells[row * cols.count + col] = values[value]! as byte
    }
    // Big endian: stride, palette offset, two byte arrays indexed by
    // glyph, the byte matrix, then the palette. No runtime expansion.
    let off = 4 + glyphs * 2 + len(cells);
    if off + len(palette) >= size { return [] }
    struct.u16be(cols.count) + struct.u16be(off) + rows.ids + cols.ids + cells + palette
}

// Each delta pair includes its on-curve bit in the low bit. Most are
// short or axis aligned. Bias signed fields so decoding needs no extension.
// Prefixes 0, 10, 110, 1110 use 2, 2, 3, 4 bytes respectively.
def ui_point(out: [byte], x: long, y: long, on: long) -> bool {
    if x >= -64 && x < 64 && y >= -64 && y < 64 {
        out += (x + 64) as byte
        out += ((y + 64) * 2 + on) as byte
    } else if (x == 0 || y == 0) && x + y >= -2048 && x + y < 2048 {
        out += struct.u16be(0x8000 | ((x + y + 2048) << 2) | (y != 0 ? 2 : 0) | on)
    } else if x >= -512 && x < 512 && y >= -512 && y < 512 {
        let word = 0xc00000 | ((x + 512) << 11) | ((y + 512) << 1) | on;
        out += (word >> 16) as byte
        out += struct.u16be(word & 0xffff)
    } else {
        if x < -4096 || x >= 4096 || y < -8192 || y >= 8192 { return false }
        struct.put_be32(out, 0xe0000000 | ((x + 4096) << 15) | ((y + 8192) << 1) | on)
    }
    true
}

type UiPaths = { glyf: [byte], tails: [str], offsets: [long] };

// Keep the bounding box and contour order. The first point of a contour
// positions it relative to the previous one. The rest describes its shape,
// so translated copies (especially icons) can reuse the exact same bytes.
def ui_simple(paths: UiPaths, b: [byte], p: long, end: long, nc: long) -> bool {
    let q = p + 10 + nc * 2;
    if nc <= 0 || q + 2 > end || struct.be16(b, q) != 0 { return false }
    let n = struct.be16(b, q - 2) + 1;
    if n > 2048 { return false }
    q += 2
    let flags: [long] = [];
    while len(flags) < n {
        if q >= end { return false }
        let fl: long = b[q];
        q++
        flags += fl
        if fl & 8 != 0 {
            if q >= end { return false }
            for i in 0.. (b[q] as long) { flags += fl }
            q++
        }
    }
    if len(flags) != n { return false }
    let deltas: [long] = [];
    for axis in 0..2 {
        for fl in flags {
            let bits = fl >> axis;
            let v = 0;
            if bits & 2 != 0 {
                if q >= end { return false }
                v = b[q] as long
                if bits & 16 == 0 { v = -v }
                q++
            } else if bits & 16 == 0 {
                if q + 2 > end { return false }
                v = struct.get_i16be(b, q)
                q += 2
            }
            deltas += v
        }
    }
    if end - q > 1 { return false }
    let out = paths.glyf;
    out += b[p:p + 10]
    let start = 0;
    for k in 0..nc {
        let stop = struct.be16(b, p + 10 + k * 2) + 1;
        if stop <= start || stop > n || stop - start > 255 { return false }
        out += (stop - start) as byte
        let tail = b"";
        for i in start..stop {
            if !ui_point(i == start ? out : tail, deltas[i], deltas[n + i], flags[i] & 1) { return false }
        }
        // A reference is always to literal points, never another reference.
        if len(tail) > 3 {
            let key = from_bytes(tail);
            let id = paths.tails.index(key);
            if id >= 0 {
                out += 0xff
                out += struct.u16be(paths.offsets[id])
                start = stop
                continue
            }
            paths.tails += key
            paths.offsets += len(out)
        }
        out += tail
        start = stop
    }
    true
}

// mkfonts emits two records pointing to one format-4 subtable. Read
// exactly that subset; an unexpected layout keeps the whole face.
def ui_cmap(cm: [byte], glyphs: long) -> { long => long } {
    if len(cm) < 36 || struct.be32(cm, 0) != 2 || struct.be32(cm, 8) != 20 || struct.be32(cm, 16) != 20 { return {} }
    if struct.be16(cm, 20) != 4 || struct.be16(cm, 22) != len(cm) - 20 { return {} }
    let span = struct.be16(cm, 26);
    if !span || span % 2 != 0 || 36 + span * 4 > len(cm) { return {} }
    let ids: { long => long } = {};
    let last = -1;
    for i in 0.. (span / 2) {
        let at = 34 + i * 2;
        let end = struct.be16(cm, at);
        let start = struct.be16(cm, at + span + 2);
        let delta = struct.be16(cm, at + span * 2 + 2);
        let p = at + span * 3 + 2;
        let ro = struct.be16(cm, p);
        if start <= last || start > end || (ro != 0 && p + ro + 2 * (end - start + 1) > len(cm)) { return {} }
        last = end
        for cp in start.. (end + 1) {
            let g = ro == 0 ? cp : struct.be16(cm, p + ro + 2 * (cp - start));
            if ro != 0 && !g { continue }
            g = (g + delta) & 65535
            if g >= glyphs { return {} }
            if g { ids[cp] = g }
        }
    }
    ids
}

// Keep original glyph numbers, including all components transitively.
// Icons bypass Regular: icon_text supplies '?' for an unknown name and
// clipped runs can also ask for an ellipsis.
def ui_fallback(tables: { str => [byte] }, glyphs: long, regular: str) -> [bool] {
    let primary = ui_tables(regular);
    if !len(primary) || len(primary["maxp"]!) < 6 { return [] }
    let covered = ui_cmap(primary["cmap"]!, struct.be16(primary["maxp"]!, 4));
    let ids = ui_cmap(tables["cmap"]!, glyphs);
    let loc = tables["loca"]!;
    let b = tables["glyf"]!;
    if !len(covered) || !len(ids) || len(loc) != (glyphs + 1) * 2 { return [] }
    let keep: [bool] = [];
    for i in 0..glyphs { keep += false }
    let work: [long] = [];
    for cp, g in ids {
        if !(cp in covered) || cp == '?' || cp == 0x2026 { work += g }
    }
    while len(work) {
        let g = work.pop()!;
        if keep[g] { continue }
        keep[g] = true
        let at = struct.be16(loc, g * 2) * 2;
        let end = struct.be16(loc, g * 2 + 2) * 2;
        if at == end { continue }
        if at + 10 > end || end > len(b) { return [] }
        if struct.get_i16be(b, at) >= 0 { continue }
        let p = at + 10;
        while true {
            if p + 4 > end { return [] }
            let flags = struct.be16(b, p);
            let child = struct.be16(b, p + 2);
            if child >= glyphs { return [] }
            work += child
            p += 4 + (flags & 1 != 0 ? 4 : 2)
            p += flags & 8 != 0 ? 2 : flags & 64 != 0 ? 4 : flags & 128 != 0 ? 8 : 0
            if p > end { return [] }
            if flags & 32 == 0 { break }
        }
    }
    keep
}

def ui_outlines(tables: { str => [byte] }, glyphs: long, count: long, keep: [bool]) -> bool {
    let b = tables["glyf"]!;
    let loc = tables["loca"]!;
    let hmtx = tables["hmtx"]!;
    // Store only advances when the original side bearings can be recovered
    // from xMin (head.flags bit 1), or are all zero as in the icon face.
    let use_min = struct.be16(tables["head"]!, 16) & 2 != 0;
    let widths = b"";
    if len(loc) != (glyphs + 1) * 2 || struct.be16(loc, 0) != 0 { return false }
    let paths: UiPaths = { glyf: [], tails: [], offsets: [] };
    // The two streams share final offsets, but a fallback contour must
    // never refer to a tail that is only present after selecting Mono.
    let more: UiPaths = { glyf: paths.glyf, tails: [], offsets: [] };
    let offsets = struct.u16be(0);
    let p = 0;
    for g in 0..glyphs {
        let end = struct.be16(loc, 2 * g + 2) * 2;
        if g < count { widths += hmtx[g * 4:g * 4 + 2] }
        let bearing = struct.be16(hmtx, 2 * (g + min(g + 1, count)));
        if end != p && (end < p + 10 || end > len(b)) { return false }
        let expected = use_min && end != p ? struct.be16(b, p + 2) : 0;
        if bearing != expected { return false }
        if end != p {
            let nc = struct.get_i16be(b, p);
            if nc == -1 { paths.glyf += b[p:end] }
            else if !ui_simple(len(keep) && !keep[g] ? more : paths, b, p, end, nc) { return false }
            p = end
        }
        if len(paths.glyf) > 65535 { return false }
        offsets += struct.u16be(len(paths.glyf))
    }
    if p != len(b) { return false }
    tables["glyf"] = paths.glyf
    tables["loca"] = offsets
    tables["hmtx"] = widths
    true
}

// Encode the whole face with one packet stream. The short matches pick
// up nearby strokes and repeated metrics. Long runs of equal bytes occur
// in the high bytes of dimensions, loca lengths and sparse kern tables.
def ui_packets(out: [byte], data: [byte]) -> void {
    let n = len(data);
    let last: [long] = [-1; 65536];
    let prev: [long] = [-1; 65536];
    for i in 0..(n - 2) {
        let triple = (struct.be16(data, i) << 8) | data[i + 2];
        let key = ((triple * 0x1e35a7bd) >> 16) & 65535;
        prev[i] = last[key]
        last[key] = i
    }
    // cost[i] is the cheapest suffix found. Prefer a literal on ties:
    // an earlier byte can extend it without another control byte.
    let cost: [long] = [0; 65536];
    let lengths = struct.zeros(n);
    let literal = 0;
    let i = n;
    while i > 0 {
        i--
        let size = literal < 64 ? literal + 1 : 1;
        let best = size + 1 + cost[i + size];
        let distance = 0;
        // Search nearest first; an older occurrence only improves the
        // price if it matches more bytes. Limit probes for common triples.
        let at = prev[i];
        let longest = 2;
        let limit = min(34, n - i);
        let probes = 0;
        while at >= 0 && longest < limit && probes < 16 {
            let d = i - at;
            if data[at + longest] == data[i + longest] {
                let k = 0;
                while k < limit && data[at + k] == data[i + k] { k++ }
                for j in (longest + 1)..(k + 1) {
                    let bytes = d == 1 ? 1 : d <= 2048 && j <= 18 ? 2 : 3;
                    let price = cost[i + j] + bytes;
                    if price < best { best = price; size = j; distance = d }
                }
                longest = max(longest, k)
            }
            at = prev[at]
            probes++
        }
        cost[i] = best
        lengths[i] = size as byte
        prev[i] = distance // no earlier position can need this link
        literal = distance == 0 ? size : 0
    }
    while i < n {
        let size: long = lengths[i];
        let d = prev[i];
        if !d {
            out += (size - 1) as byte
            out += data[i:i + size]
        } else if d == 1 {
            out += (64 + size - 3) as byte
        } else if d <= 2048 && size <= 18 {
            out += struct.u16be(0x8000 | ((size - 3) << 11) | (d - 1))
        } else {
            out += (96 + size - 3) as byte
            out += struct.u16be(d)
        }
        i += size
    }
}

def ui_store_face(words: [byte], loc: long, glyf: [byte], count: long, keep: [bool], extra: bool) -> str {
    let base = len(words);
    let size = base + len(glyf);
    if size > 65535 { return from_bytes(words + glyf) }
    let bounds = b"";
    let missing = struct.zeros(10);
    let components = b"";
    let paths = b"";
    // Record lengths instead of absolute loca offsets. Group each of
    // the five header fields across glyphs: bounds repeat across a face.
    let p = 0;
    for g in 0..count {
        let q = loc + 2 * (g + 1);
        let end = struct.be16(words, q);
        words[q] = ((end - p) >> 8) as byte
        words[q + 1] = (end - p) as byte
        if end == p { continue }
        let deferred = len(keep) > 0 && !keep[g];
        if deferred != extra {
            // A zero-contour header reserves the exact range in the
            // fallback face. YUI+ supplies only those missing records.
            if !extra { bounds += missing }
            p = end
            continue
        }
        bounds += glyf[p:p + 10]
        if struct.get_i16be(glyf, p) < 0 { components += glyf[p + 10:end] }
        else { paths += glyf[p + 10:end] }
        p = end
    }
    // Split the high and low bytes of table words. Transpose glyph
    // headers bytewise too; leave composite records and paths intact.
    let data = b"";
    if !extra {
        for col in 0..2 { for i in 0..(base / 2) { data += words[2 * i + col] } }
    }
    let stride = len(bounds) / 10;
    for col in 0..10 { for row in 0..stride { data += bounds[10 * row + col] } }
    data += components
    // Big-endian YUI3 header: decoded length, glyph count, loca and
    // glyf offsets, header column stride and start of the path stream.
    let out = extra ? b"YUI+" : b"YUI3";
    for field in [size, count, loc, base, stride, len(data)] { out += struct.u16be(field) }
    data += paths
    ui_packets(out, data)
    from_bytes(out)
}

def ui_tables(raw: str) -> { str => [byte] } {
    let b = bytes(raw);
    if len(b) < 12 || struct.be32(b, 0) != 0x00010000 { return {} }
    let n = struct.be16(b, 4);
    let end = 12 + 16 * n;
    if n > 32 || end > len(b) { return {} }
    let tables: { str => [byte] } = {};
    // mkfonts writes contiguous, padded tables in a different order from
    // the directory. Reject duplicates, overlaps or unaccounted-for data.
    let total = end;
    for i in 0..n {
        let r = 12 + i * 16;
        let tag = raw[r:r + 4];
        let at = struct.be32(b, r + 8);
        let size = struct.be32(b, r + 12);
        if tag in tables || at < end || at % 4 != 0 || at + size > len(b) { return {} }
        for j in 0..i {
            let prev = struct.be32(b, 20 + j * 16);
            if at < prev + struct.be32(b, 24 + j * 16) && at + size > prev { return {} }
        }
        tables[tag] = b[at:at + size]
        total += (size + 3) & -4
    }
    if total != len(b) { return {} }
    for tag in ["head", "hhea", "maxp", "hmtx", "loca", "glyf", "cmap"] {
        if !(tag in tables) { return {} }
    }
    tables
}

// Only the two Mono embeds supply Regular. Produce the same complete
// face for both if splitting is unsupported: the selector applies only
// YUI+ payloads, so ordinary sfnt and older compilers still work.
def ui_font_data(raw: str, regular = "", extra = false) -> str {
    let tables = ui_tables(raw);
    if !len(tables) { return raw }
    let b = bytes(raw);
    let n = struct.be16(b, 4);
    let end = 12 + 16 * n;
    let head = tables["head"]!;
    let hhea = tables["hhea"]!;
    let maxp = tables["maxp"]!;
    if len(head) < 54 || struct.be16(head, 50) != 0 || len(hhea) < 36 || len(maxp) < 6 { return raw }
    let glyphs = struct.be16(maxp, 4);
    let count = struct.be16(hhea, 34);
    let hmtx = tables["hmtx"]!;
    if !count || count > glyphs || len(hmtx) != 2 * (count + glyphs) { return raw }
    if "kern" in tables {
        let k = tables["kern"]!;
        let classes = ui_class_kern(k, 0, len(k), glyphs);
        if !len(classes) { return raw }
        tables["kern"] = classes
    }
    let keep: [bool] = [];
    if regular != "" { keep = ui_fallback(tables, glyphs, regular) }
    if !ui_outlines(tables, glyphs, count, keep) { return raw }

    // All other tables, notably cmap and the licensing metadata, are verbatim.
    let out = b"YUI2";
    out += b[4:12]
    let body = b"";
    let loc = 0;
    let base = end;
    for tag, table in tables { if tag != "glyf" { base += (len(table) + 3) & -4 } }
    for i in 0..n {
        let r = 12 + i * 16;
        let tag = raw[r:r + 4];
        let table = tables[tag]!;
        out += b[r:r + 8]
        struct.put_be32(out, tag == "glyf" ? base : end + len(body))
        struct.put_be32(out, len(table))
        if tag == "glyf" { continue }
        if tag == "loca" { loc = end + len(body) }
        body += table
        while len(body) % 4 != 0 { body += 0 }
    }
    out += body
    if len(keep) { return ui_store_face(out, loc, tables["glyf"]!, glyphs, keep, extra) }
    let data = ui_store_face(out, loc, tables["glyf"]!, glyphs, keep, false);
    len(data) < len(raw) ? data : raw
}
