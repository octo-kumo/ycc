// std/struct.y — pack and unpack numbers into binary strings ([byte]).
//
// The building blocks of file headers and binary layouts. A "binary
// string" is a plain [byte] array (b"..." literals are the same type):
// concatenate with `+` (which makes a NEW array), cut with slices, and
// print with the Python-style b'...' repr.
//
//     import struct;
//
//     let hdr = struct.u32be(0x7f454c46) + struct.u16le(2) + struct.pad(10);
//     if (struct.get_u32be(hdr, 0) == 0x7f454c46) { println("ELF magic") };
//
// Every fixed-width writer takes a long and produces exactly its width;
// the readers take (bytes, offset) and do NO bounds checking of their own
// -- an offset past the end trips the runtime's index trap (y_oob) and
// exits 1, so slice first for untrusted input.

export { u8, u16le, u16be, u32le, u32be, u64le, u64be,
    i8, i16le, i16be, i32le, i32be, i64le, i64be,
    pad, fill, zeros, cstr, width_of,
    get_u8, get_i8, get_u16le, get_u16be, get_i16le, get_i16be,
    get_u32le, get_u32be, get_i32le, get_i32be,
    get_u64le, get_u64be, get_i64le, get_i64be,
    be16, be32, be64, le16, le32, le64, put_be32, put_le32,
    hex, unhex, b64_encode, b64_decode,
    pack, unpack };

// ── byte plumbing ─────────────────────────────────────────────────────
// The low 8 bits of v's two's-complement pattern, and the value shifted
// right by one byte (arithmetic shift: negative values keep their sign
// bits, so iN and uN writers share one implementation).

def low_byte(v: long) -> long {
    v & 255
};

def shr8(v: long) -> long {
    (v - low_byte(v)) / 256
};

// ── writers: one value -> its bytes ───────────────────────────────────

def u8(v: long) -> [byte] {
    let o: [byte] = [0; 1];
    o[0] = low_byte(v) as byte;
    o
};

def u16le(v: long) -> [byte] {
    let o: [byte] = [0; 2];
    o[0] = low_byte(v) as byte;
    o[1] = low_byte(shr8(v)) as byte;
    o
};

def u16be(v: long) -> [byte] {
    let o: [byte] = [0; 2];
    o[0] = low_byte(shr8(v)) as byte;
    o[1] = low_byte(v) as byte;
    o
};

def u32le(v: long) -> [byte] {
    let o: [byte] = [0; 4];
    o[0] = low_byte(v) as byte;
    o[1] = low_byte(shr8(v)) as byte;
    o[2] = low_byte(shr8(shr8(v))) as byte;
    o[3] = low_byte(shr8(shr8(shr8(v)))) as byte;
    o
};

def u32be(v: long) -> [byte] {
    let o: [byte] = [0; 4];
    o[0] = low_byte(shr8(shr8(shr8(v)))) as byte;
    o[1] = low_byte(shr8(shr8(v))) as byte;
    o[2] = low_byte(shr8(v)) as byte;
    o[3] = low_byte(v) as byte;
    o
};

def u64le(v: long) -> [byte] {
    let o: [byte] = [0; 8];
    let x = v;
    let i = 0;
    while (i < 8) {
        o[i] = low_byte(x) as byte;
        x = shr8(x);
        i = i + 1;
    };
    o
};

def u64be(v: long) -> [byte] {
    let o: [byte] = [0; 8];
    let x = v;
    let i = 8;
    while (i > 0) {
        i = i - 1;
        o[i] = low_byte(x) as byte;
        x = shr8(x);
    };
    o
};

// The signed writers spell the same bits: two's complement is the pattern.
def i8(v: long) -> [byte] { u8(v) };
def i16le(v: long) -> [byte] { u16le(v) };
def i16be(v: long) -> [byte] { u16be(v) };
def i32le(v: long) -> [byte] { u32le(v) };
def i32be(v: long) -> [byte] { u32be(v) };
def i64le(v: long) -> [byte] { u64le(v) };
def i64be(v: long) -> [byte] { u64be(v) };

// n zero bytes; n bytes of one value. Sizes are runtime, so these grow
// a heap [byte] (`+=` pushes one non-array value).
def pad(n: long) -> [byte] {
    let o: [byte] = [];
    let i = 0;
    while (i < n) {
        o += 0;
        i = i + 1;
    };
    o
};

def fill(n: long, v: long) -> [byte] {
    let o: [byte] = [];
    let i = 0;
    while (i < n) {
        o += low_byte(v) as byte;
        i = i + 1;
    };
    o
};

// ── readers: the value at an offset ───────────────────────────────────

def get_u8(b: [byte], off: long) -> long {
    b[off]
};

def get_i8(b: [byte], off: long) -> long {
    let cv: long = b[off];
    if (cv < 128) { cv } else { cv - 256 }
};

def get_u16le(b: [byte], off: long) -> long {
    b[off] + 256 * b[off + 1]
};

def get_u16be(b: [byte], off: long) -> long {
    256 * b[off] + b[off + 1]
};

def get_i16le(b: [byte], off: long) -> long {
    let u = get_u16le(b, off);
    if (u < 32768) { u } else { u - 65536 }
};

def get_i16be(b: [byte], off: long) -> long {
    let u = get_u16be(b, off);
    if (u < 32768) { u } else { u - 65536 }
};

def get_u32le(b: [byte], off: long) -> long {
    b[off] + 256 * b[off + 1] + 65536 * b[off + 2] + 16777216 * b[off + 3]
};

def get_u32be(b: [byte], off: long) -> long {
    16777216 * b[off] + 65536 * b[off + 1] + 256 * b[off + 2] + b[off + 3]
};

def get_i32le(b: [byte], off: long) -> long {
    let u = get_u32le(b, off);
    if (u < 2147483648) { u } else { u - 4294967296 }
};

def get_i32be(b: [byte], off: long) -> long {
    let u = get_u32be(b, off);
    if (u < 2147483648) { u } else { u - 4294967296 }
};

def get_u64le(b: [byte], off: long) -> long {
    let x = 0;
    let i = 8;
    while (i > 0) {
        i = i - 1;
        x = (x << 8) | b[off + i];
    };
    x
};

def get_u64be(b: [byte], off: long) -> long {
    let x = 0;
    let i = 0;
    while (i < 8) {
        x = (x << 8) | b[off + i];
        i = i + 1;
    };
    x
};

// The i64 readers are the same words: a long IS the signed pattern — and
// so are the u64 readers (a `long` is 64 bits with no unsigned reading of
// it, so a u64 value with the top bit set comes back as its negative
// two's complement; the i64 spelling just says so out loud).
def get_i64le(b: [byte], off: long) -> long { get_u64le(b, off) };
def get_i64be(b: [byte], off: long) -> long { get_u64be(b, off) };

// ── bulk pack/unpack over a format ────────────────────────────────────
// A format is a comma-separated list of the writer/reader names:
//     pack("u32be,i16le,pad", [1, -2, 4])   -- pad takes its width
//     pack("u8,fill", [65, 66])             -- u8 takes a value, fill a byte
//     unpack("u32be,i16le", hdr)            -- reads two values
//
// A format carries one value per name, and each name says what its value is:
// a writer takes the value to store, `pad` a width, `fill` the byte to store.
// To write n bytes of one byte, call fill(n, v) itself.
// pack reads vals[i] for name i, so the two lists must line up: a format
// longer than the value list runs off the end (index trap), and names are
// trimmed, so "u32be, u16le" and "u32be,u16le" are the same format. An
// unknown name prints to stdout and exits 1.

def pack_one(name: str, v: long) -> [byte] {
    if (name == "u8") { u8(v) }
    else if (name == "i8") { i8(v) }
    else if (name == "u16le") { u16le(v) }
    else if (name == "u16be") { u16be(v) }
    else if (name == "i16le") { i16le(v) }
    else if (name == "i16be") { i16be(v) }
    else if (name == "u32le") { u32le(v) }
    else if (name == "u32be") { u32be(v) }
    else if (name == "i32le") { i32le(v) }
    else if (name == "i32be") { i32be(v) }
    else if (name == "u64le") { u64le(v) }
    else if (name == "u64be") { u64be(v) }
    else if (name == "i64le") { i64le(v) }
    else if (name == "i64be") { i64be(v) }
    else if (name == "pad") { pad(v) }
    // `fill`'s value is the BYTE, not a count: a format carries one value, so
    // there is no way to spell "n bytes of v" in a format string (that is what
    // fill(n, v) is for), and the old `fill(v, 0)` read the value as the count
    // and hardcoded 0 as the byte -- so pack("fill", [3]) came out as three
    // zero bytes, exactly pad(3), and the format could never fill with
    // anything but zero.
    else if (name == "fill") { fill(1, v) }
    else {
        print("struct.pack: unknown format '" + name + "'\n");
        exit(1);
        // Unreachable (exit never returns), but the arm still has to
        // produce a [byte]: arms that disagree make the whole `if` void,
        // and pack's `out += pack_one(...)` cannot take a void value.
        let none: [byte] = [];
        none
    }
};

def pack(fmt: str, vals: [long]) -> [byte] {
    let names = split(fmt, ",");
    let out: [byte] = [];
    let i = 0;
    while (i < len(names)) {
        out += pack_one(trim(names[i]), vals[i]);
        i = i + 1;
    };
    out
};

def unpack_one(name: str, b: [byte], off: long) -> long {
    if (name == "u8") { get_u8(b, off) }
    else if (name == "i8") { get_i8(b, off) }
    else if (name == "u16le") { get_u16le(b, off) }
    else if (name == "u16be") { get_u16be(b, off) }
    else if (name == "i16le") { get_i16le(b, off) }
    else if (name == "i16be") { get_i16be(b, off) }
    else if (name == "u32le") { get_u32le(b, off) }
    else if (name == "u32be") { get_u32be(b, off) }
    else if (name == "i32le") { get_i32le(b, off) }
    else if (name == "i32be") { get_i32be(b, off) }
    else if (name == "u64le") { get_u64le(b, off) }
    else if (name == "u64be") { get_u64be(b, off) }
    else if (name == "i64le") { get_i64le(b, off) }
    else if (name == "i64be") { get_i64be(b, off) }
    else if (name == "fill") { get_u8(b, off) }
    else {
        print("struct.unpack: unknown format '" + name + "'\n");
        exit(1);
        0
    }
};

// The width of a format name: what unpack advances by after reading one.
// The four 64-bit names used to come out of an `else { 8 }` that answered 8
// for `pad`, for `fill` and for a typo alike -- right by accident for the
// 64-bit names, wrong for the other two. `fill` is one byte. `pad` has no
// width at all: its width is the value the format carries, not a property of
// the name. So both of those now say what they are, which is the answer a
// program needs before it hands a `pad` to unpack: that `pad` is something
// you pack with and not something you read back.
def width_of(name: str) -> long {
    if (name == "u8") { 1 }
    else if (name == "i8") { 1 }
    else if (name == "u16le") { 2 }
    else if (name == "u16be") { 2 }
    else if (name == "i16le") { 2 }
    else if (name == "i16be") { 2 }
    else if (name == "u32le") { 4 }
    else if (name == "u32be") { 4 }
    else if (name == "i32le") { 4 }
    else if (name == "i32be") { 4 }
    else if (name == "u64le") { 8 }
    else if (name == "u64be") { 8 }
    else if (name == "i64le") { 8 }
    else if (name == "i64be") { 8 }
    else if (name == "fill") { 1 }
    else if (name == "pad") {
        print("struct.width_of: 'pad' has no width of its own (it is the value a format carries)\n");
        exit(1);
        0
    }
    else {
        print("struct.width_of: unknown format '" + name + "'\n");
        exit(1);
        0
    }
};

def unpack(fmt: str, b: [byte]) -> [long] {
    let names = split(fmt, ",");
    let out: [long] = [];
    let off = 0;
    let i = 0;
    while (i < len(names)) {
        let nm = trim(names[i]);
        // `out += v` (not `out += [v]`) appends ONE element — `+= [v]`
        // would append the single-element array itself as an element.
        out += unpack_one(nm, b, off);
        off += width_of(nm);
        i = i + 1;
    };
    out
};

// ── base64 (RFC 4648, with padding) ────────────────────────────────────
// The alphabet's byte offset, or -1 for anything that is not one (so a
// decoder skips whitespace and stray characters the way PEM needs it to).
def b64_value(c: byte) -> long {
    if (c >= 'A' && c <= 'Z') { c - 'A' }
    else if (c >= 'a' && c <= 'z') { c - 'a' + 26 }
    else if (c >= '0' && c <= '9') { c - '0' + 52 }
    else if (c == '+') { 62 }
    else if (c == '/') { 63 }
    else { -1 }
};

// The alphabet's one character at offset v.
def b64_char(v: long) -> str {
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"[v:v + 1]
};

// The bytes b encodes: three in, four characters out, the tail padded with
// "=" to a multiple of four. One byte -> two characters and "==", two -> three
// and "=".
def b64_encode(b: [byte]) -> str {
    let out = "";
    let i = 0;
    let full = len(b) - len(b) % 3;
    while (i < full) {
        let n = (b[i] * 65536) + (b[i + 1] * 256) + b[i + 2];
        out = out + b64_char((n >> 18) & 63) + b64_char((n >> 12) & 63)
        + b64_char((n >> 6) & 63) + b64_char(n & 63);
        i = i + 3;
    };
    if (full < len(b)) {
        // The tail is the last 16 bits of an 18-bit group: one byte leaves its
        // low 8 bits in the top byte and the group's low two characters are
        // padding, two bytes fill 16 bits and leave one character.
        let rem = len(b) - full;
        let n = b[full] * 65536;
        let third = "=";
        if (rem == 2) {
            n = n + b[full + 1] * 256;
            third = b64_char((n >> 6) & 63);
        };
        out = out + b64_char((n >> 18) & 63) + b64_char((n >> 12) & 63)
        + third + "=";
    };
    out
};

// The bytes text s encodes: other characters are skipped, and "=" ends it
// (so a PEM block's line breaks are free and its trailing padding is not
// read as data).
def b64_decode(s: str) -> [byte] {
    let out: [byte] = [];
    let acc = 0;
    let bits = 0;
    let i = 0;
    while (i < len(s) && s[i] != '=') {
        let v = b64_value(s[i]);
        if (v >= 0) {
            acc = ((acc << 6) | v) & 0xffffff;
            bits = bits + 6;
            if (bits >= 8) {
                bits = bits - 8;
                out += ((acc >> bits) & 255) as byte;
            };
        };
        i = i + 1;
    };
    out
};

ndef y_struct_zeros(n: long) -> [byte] = "y_bytes_zero";

/** Allocate `n` zero bytes. */
def zeros(n: long) -> [byte] {
    if (n <= 0) { return []; };
    y_struct_zeros(n)
};

/** NUL-terminated copy of `s` as bytes. */
def cstr(s: str) -> [byte] {
    let out = bytes(s);
    out += 0;
    out
};

/** Big-endian unsigned readers (short aliases for `get_u16be`/`get_u32be`/`get_u64be`). */
def be16(b: [byte], off: long) -> long { get_u16be(b, off) };
def be32(b: [byte], off: long) -> long { get_u32be(b, off) };
def be64(b: [byte], off: long) -> long { get_u64be(b, off) };

/** Little-endian unsigned readers (short aliases for `get_u16le`/`get_u32le`/`get_u64le`). */
def le16(b: [byte], off: long) -> long { get_u16le(b, off) };
def le32(b: [byte], off: long) -> long { get_u32le(b, off) };
def le64(b: [byte], off: long) -> long { get_u64le(b, off) };

/** Append `v` as 4 big-endian bytes to `out`. */
def put_be32(out: [byte], v: long) -> void {
    out += ((v >> 24) & 255) as byte;
    out += ((v >> 16) & 255) as byte;
    out += ((v >> 8) & 255) as byte;
    out += (v & 255) as byte;
};

/** Append `v` as 4 little-endian bytes to `out`. */
def put_le32(out: [byte], v: long) -> void {
    out += (v & 255) as byte;
    out += ((v >> 8) & 255) as byte;
    out += ((v >> 16) & 255) as byte;
    out += ((v >> 24) & 255) as byte;
};

def hex_nibble(c: long) -> long {
    if (c >= '0' && c <= '9') { c - '0' }
    else if (c >= 'a' && c <= 'f') { c - 'a' + 10 }
    else if (c >= 'A' && c <= 'F') { c - 'A' + 10 }
    else { -1 }
};

/** Lowercase hexadecimal encoding of `b`. */
def hex(b: [byte]) -> str {
    let digits = "0123456789abcdef";
    let out = "";
    for x in b {
        let v = x & 255;
        let hi = v >> 4;
        let lo = v & 15;
        out += digits[hi:hi + 1] + digits[lo:lo + 1];
    };
    out
};

/** Decode hexadecimal text to bytes (skips ASCII whitespace). */
def unhex(s: str) -> [byte] {
    let out: [byte] = [];
    let i = 0;
    let hi = -1;
    while (i < len(s)) {
        let c = s[i];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ':') {
            i += 1;
            continue;
        };
        let n = hex_nibble(c);
        if (n < 0) { return out; };
        if (hi < 0) {
            hi = n;
        } else {
            out += ((hi << 4) | n) as byte;
            hi = -1;
        };
        i += 1;
    };
    out
};
