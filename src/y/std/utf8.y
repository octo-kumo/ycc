// std/utf8.y -- the UTF-8 encoding of a codepoint, as a `str`.
// `import utf8;` and call through the namespace: `utf8.chr(0x2588)`.
//
// `chr` (the builtin) is the inverse of `ord`, and `ord` reads a BYTE, so
// `chr(9608)` is faithfully one byte (0x88) and is not the block U+2588 it
// looks like. That is not a bug in `chr` -- regex.y and str.y's number
// formatting depend on it staying byte-exact -- it is a gap in the set of
// tools, and every renderer in the examples campaign filled it by hand with a
// byte buffer and its own encoder (`fb.utf8_byte` writes into the caller's
// array, so a frame of text could not be built as a `str` at all). This is
// the sibling that builds the string.

export {
    Error, Builder, builder, chr, len_of, scalar_width, decode_scalar,
    invalid_at, codes, codes_strict, push_byte, push_cp, push_str, push_long,
    build, reset
};

type Error = { message: str, offset: long };

def scalar(cp: long) -> bool {
    cp >= 0 && cp < 1114112 && (cp < 55296 || cp > 57343)
};

/** Encode a Unicode scalar as UTF-8. Invalid values return an empty string. */
def chr(cp: long) -> str {
    if (!scalar(cp)) {
        ""
    } else if (cp < 128) {
        let b: [byte; 1] = [0; 1];
        b[0] = cp as byte;
        from_bytes(b)
    } else if (cp < 2048) {
        let b: [byte; 2] = [0; 2];
        b[0] = (192 + cp / 64) as byte;
        b[1] = (128 + cp % 64) as byte;
        from_bytes(b)
    } else if (cp < 65536) {
        let b: [byte; 3] = [0; 3];
        b[0] = (224 + cp / 4096) as byte;
        b[1] = (128 + (cp / 64) % 64) as byte;
        b[2] = (128 + cp % 64) as byte;
        from_bytes(b)
    } else if (cp < 1114112) {
        let b: [byte; 4] = [0; 4];
        b[0] = (240 + cp / 262144) as byte;
        b[1] = (128 + (cp / 4096) % 64) as byte;
        b[2] = (128 + (cp / 64) % 64) as byte;
        b[3] = (128 + cp % 64) as byte;
        from_bytes(b)
    } else {
        ""
    }
};

// How many bytes `chr(cp)` is: 0 for a value it cannot encode. Written out
// rather than measured so a caller can size a buffer without building the
// string.
def len_of(cp: long) -> long {
    if (!scalar(cp)) { 0 }
    else if (cp < 128) { 1 }
    else if (cp < 2048) { 2 }
    else if (cp < 65536) { 3 }
    else if (cp < 1114112) { 4 }
    else { 0 }
};

// A decoded scalar in the high bits and its width in the low three bits.
// Return zero for an invalid leading byte or an incomplete sequence.
def decode_scalar(s: str, i: long) -> long {
    let first = byte_at(s, i);
    if (first < 128) { return first * 8 + 1; };
    let cp = 0;
    let width = 0;
    let minimum = 0;
    if (first >= 194 && first < 224) {
        cp = first - 192; width = 2; minimum = 128;
    } else if (first >= 224 && first < 240) {
        cp = first - 224; width = 3; minimum = 2048;
    } else if (first >= 240 && first <= 244) {
        cp = first - 240; width = 4; minimum = 65536;
    } else { return 0; };
    if (width > len(s) - i) { return 0; };
    for j in 1..width {
        let next = byte_at(s, i + j);
        if (next < 128 || next >= 192) { return 0; };
        cp = cp * 64 + next - 128;
    };
    if (cp < minimum || !scalar(cp)) { 0 } else { cp * 8 + width }
};

/** Width in bytes of the scalar beginning at offset, or zero for an out-of-range
offset or an invalid sequence. */
def scalar_width(s: str, offset: long) -> long {
    if (offset < 0 || offset >= len(s)) { 0 } else { decode_scalar(s, offset) & 7 }
};

/** The byte offset of the first invalid UTF-8 sequence, or none. */
def invalid_at(s: str) -> long? {
    let i = 0;
    while (i < len(s)) {
        let decoded = decode_scalar(s, i);
        if (decoded == 0) { return some(i); };
        i += decoded & 7;
    };
    none
};

/** Decode UTF-8, consuming one byte for each U+FFFD on malformed input. */
def codes(s: str) -> [long] {
    let out: [long] = [];
    let i = 0;
    while (i < len(s)) {
        let decoded = decode_scalar(s, i);
        if (decoded == 0) {
            out += 65533;
            i += 1;
        } else {
            out += decoded >> 3;
            i += decoded & 7;
        };
    };
    out
};

/** Decode valid UTF-8, returning an error at the first malformed sequence. */
def codes_strict(s: str) -> Result<[long], Error> {
    let out: [long] = [];
    let i = 0;
    while (i < len(s)) {
        let decoded = decode_scalar(s, i);
        if (decoded == 0) { return { error: { message: "invalid UTF-8", offset: i } }; };
        out += decoded >> 3;
        i += decoded & 7;
    };
    { value: out }
};

// ── a string builder ────────────────────────────────────────────────────
// A render loop builds its frame one glyph at a time. `s += chr(n)` allocates a
// string per glyph and `s += n` is a type error (a `str` takes a `str`), so the
// loop wanted a byte buffer and its own encoder. A Builder is that buffer: the
// pushes append in place (amortized O(1), nothing allocated per glyph) and
// `build` makes the one `str` at the end.
type Builder = { buf: [byte] };

def new Builder() {
    let b: [byte] = [];
    { buf: b }
};

def builder() -> Builder {
    new Builder()
};

// Appends the low eight bits of `n` as one byte.
def (sb: Builder) push_byte(n: long) -> void {
    sb.buf += n as byte;
};

// Appends the UTF-8 of `cp` (chr's width table); a value that cannot be
// encoded appends nothing.
def (sb: Builder) push_cp(cp: long) -> void {
    if (!scalar(cp)) {
    } else if (cp < 128) {
        sb.buf += cp as byte;
    } else if (cp < 2048) {
        sb.buf += (192 + cp / 64) as byte;
        sb.buf += (128 + cp % 64) as byte;
    } else if (cp < 65536) {
        sb.buf += (224 + cp / 4096) as byte;
        sb.buf += (128 + (cp / 64) % 64) as byte;
        sb.buf += (128 + cp % 64) as byte;
    } else if (cp < 1114112) {
        sb.buf += (240 + cp / 262144) as byte;
        sb.buf += (128 + (cp / 4096) % 64) as byte;
        sb.buf += (128 + (cp / 64) % 64) as byte;
        sb.buf += (128 + cp % 64) as byte;
    };
};

// Appends the bytes of `s`.
def (sb: Builder) push_str(s: str) -> void {
    let n = len(s);
    let i = 0;
    while (i < n) {
        sb.buf += byte_at(s, i) as byte;
        i = i + 1;
    };
};

// Appends `n` in decimal, as `n as str` writes it, without making a string.
// The digits are taken from the negative side so that the most negative long,
// which has no positive twin, comes out right.
def (sb: Builder) push_long(n: long) -> void {
    let v = n;
    if (n < 0) { sb.buf += 45; } else { v = 0 - n; };
    let start = len(sb.buf);
    let go = true;
    while (go) {
        sb.buf += (48 - v % 10) as byte;
        v = v / 10;
        go = v != 0;
    };
    let lo = start;
    let hi = len(sb.buf) - 1;
    while (lo < hi) {
        let t = sb.buf[lo];
        sb.buf[lo] = sb.buf[hi];
        sb.buf[hi] = t;
        lo = lo + 1;
        hi = hi - 1;
    };
};

// The bytes pushed so far, as a str. The builder keeps its contents, so a
// frame can be built, read and extended.
def (sb: Builder) build() -> str {
    from_bytes(sb.buf)
};

// Forgets the contents: the next push starts an empty string.
def (sb: Builder) reset() -> void {
    let b: [byte] = [];
    sb.buf = b;
};
