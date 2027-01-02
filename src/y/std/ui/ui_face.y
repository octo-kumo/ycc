// Storage for compiler-generated UI_FACE_ constants only. Rebuild the
// random-access YUI2 tables once, never on glyph lookup or an atlas reset.
import std.struct;
import ui_mem as mem;

export { unpack };

// Copy forwards even when a stroke repeats over itself.
ndef copy_fwd(dst: *byte, src: *byte, n: long) -> long = "y_copy_fwd";

def copy(dst: [byte], pos: long, src: [byte], at: long, n: long) -> void {
    if n <= 0 { return; }
    assert pos >= 0 && pos + n <= len(dst) && at >= 0 && at + n <= len(src);
    copy_fwd(&dst[pos], &src[at], n);
}

def unpack(data: str, face: [byte]) -> void {
    let b = bytes(data);
    let extra = b[3] == '+';
    let size = struct.be16(b, 4);
    mem.room(face, size);
    let count = struct.be16(b, 6);
    let loc = struct.be16(b, 8);
    let base = struct.be16(b, 10);
    let stride = struct.be16(b, 12);
    let paths = struct.be16(b, 14);
    let buf = struct.zeros(size);
    // Packet tags: 00 = literals, 010 = repeat last byte,
    // 011 = full distance, 1 = short match in the last 2048 bytes.
    let p = 16;
    let i = 0;
    while p < len(b) {
        let t: long = b[p];
        p++;
        if t < 64 {
            copy(buf, i, b, p, t + 1);
            i += t + 1;
            p += t + 1;
            continue;
        }
        let distance = 1;
        let n = (t & 31) + 3;
        if t >= 128 {
            n = ((t - 128) >> 3) + 3;
            distance = ((t & 7) << 8) + b[p] + 1;
            p++;
        } else if t >= 96 {
            distance = struct.be16(b, p);
            p += 2;
        }
        copy(buf, i, buf, i - distance, n);
        i += n;
    }
    // Restore absolute loca offsets and interleave the columns of
    // header fields with the corresponding components or contours.
    // YUI+ has no tables: it fills zero-contour holes in an already
    // decoded face, without moving any of its tables or glyphs.
    let header = extra ? 0 : base;
    let half = header / 2;
    for j in 0..half {
        face[j * 2] = buf[j];
        face[j * 2 + 1] = buf[j + half];
    }
    let component = header + 10 * stride;
    let stroke = paths;
    let offset = 0;
    for g in 0..count {
        let q = loc + (g + 1) * 2;
        let start = base + offset;
        let n = 0;
        if extra {
            let end = struct.be16(face, q);
            n = end - offset;
            offset = end;
            if !n || struct.be16(face, start) != 0 { continue; }
        } else {
            n = struct.be16(face, q);
            offset += n;
            face[q] = (offset >> 8) as byte;
            face[q + 1] = offset as byte;
            if !n { continue; }
        }
        for col in 0..10 { face[start + col] = buf[header + col * stride]; }
        header++;
        let nc = struct.get_i16be(face, start);
        if !nc { continue; }
        if nc < 0 {
            copy(face, start + 10, buf, component, n - 10);
            component += n - 10;
        } else {
            copy(face, start + 10, buf, stroke, n - 10);
            stroke += n - 10;
        }
    }
}
