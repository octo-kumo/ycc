// Runtime helpers compiled into the std pack and linked by reserved y_ labels.
// Arguments use the Y stack convention; asm primitives live in arch/*.s.

def y_put_hstr(s: str) -> long {
    os_call("y_os_write", 1, s, len(s))
};
def y_eput_hstr(s: str) -> long {
    os_call("y_os_write", 2, s, len(s))
};
def y_print_hstr(s: str) -> long {
    y_put_hstr(s);
    y_put_hstr("\n");
    0
};

// The high half of u64 needs one unsigned division by ten. Dividing the
// logical half by five gives the same quotient, which fits a signed long.
def y_u64_to_str(x: long) -> str {
    if (x >= 0) { return x as str; };
    let h = x >>> 1;
    let q = h / 5;
    (q as str) + chr(48 + (h % 5) * 2 + (x & 1))
};
def y_bool_tostr(b: bool) -> str {
    if (b) { "true" } else { "false" }
};

// The print/put/eput family: every value becomes a string first,
// so the only output primitive is a byte write above.
// println(<integer>) formats into a stack buffer through the arch layer
// (y_os_print_int), so it allocates nothing: a program that only prints
// numbers never links the allocator -- or the collector behind it. A
// program may still shadow this def to intercept println(int).
def y_print_long(v: long) -> long { os_call("y_os_print_int", v) };
def y_print_bool(b: bool) -> long { y_print_hstr(y_bool_tostr(b)) };
def y_print_float(f: float) -> long { y_print_hstr(f as str) };

// ord(s) = code of the first byte, -1 when empty. chr(n) is its
// inverse. Both work through the [byte] bridge.
def y_str_ord(s: str) -> long {
    if (len(s) > 0) { byte_at(s, 0) } else { -1 }
};
def y_str_chr(n: long) -> str {
    let b: [byte; 1] = [0; 1];
    b[0] = n as byte;
    from_bytes(b)
};

// a[lo:hi] = src, for any element width: the range
// must lie inside a and hold exactly len(src) elements.
def y_setslice_check(n: long, lo: long, hi: long, m: long) -> long {
    if (lo < 0 || hi > n || lo > hi) {
        y_eput_hstr("runtime error: slice assignment out of bounds\n");
        exit(1);
        0
    } else if (hi - lo != m) {
        y_eput_hstr("runtime error: slice assignment length mismatch\n");
        exit(1);
        0
    } else { 0 }
};
// n bytes front to back (prelude.s): the order an element-by-element loop
// takes, so a source that overlaps the destination reads what that loop would.
ndef y_copy_fwd(dst: *byte, src: *byte, n: long) -> long = "y_copy_fwd";
// Lengths are element counts. Access only the headers and byte addresses.
def y_arr_setslice(dst: [byte], lo: long, hi: long, src: [byte], stride: long) -> long {
    y_setslice_check(len(dst), lo, hi, len(src));
    if (hi > lo) { y_copy_fwd(dst.ptr + lo * stride, src.ptr, (hi - lo) * stride); };
    0
};

// The fall-through of a match the checker proved exhaustive.
def y_match_fail() -> long {
    y_eput_hstr("runtime error: no match arm matched\n");
    exit(1);
    0
};

// A shift by a negative count: `x << n`, `>>` and `>>>` jump here (x86
// would quietly shift by the count's low 6 bits).
def y_shift_neg() -> long {
    y_eput_hstr("runtime error: negative shift count\n");
    exit(1);
    0
};

// Conversion ABI: an integer travels in a long. Negative widths are signed;
// the only unsigned source that can set bit 63 is a u64.
def y_wrap_int(x: long, width: long) -> long {
    if (width < 0) {
        let shift = 64 + width;
        (x << shift) >> shift
    } else {
        let shift = 64 - width;
        (x << shift) >>> shift
    }
};

def y_check_int(x: long, unsigned64: long, width: long) -> long? {
    if (width == 64) {
        if (x < 0 && unsigned64 == 0) { return none; };
    } else {
        if (x < 0 && unsigned64 != 0) { return none; };
        if (y_wrap_int(x, width) != x) { return none; };
    };
    some(x)
};

// mag is an unsigned word. A negative magnitude can reach 2^63 exactly,
// but anything larger would wrap to a positive long when negated.
def y_check_magnitude(mag: long, neg: bool, width: long) -> long? {
    if (!neg) { return y_check_int(mag, 1, width); };
    let x = 0 - mag;
    if (x > 0) { none } else { y_check_int(x, 0, width) }
};

// Whitespace around a number is allowed; nothing else is. 32 space, 9 tab,
// 10 newline, 11 vertical tab, 12 form feed, 13 return.
def y_is_space(c: byte) -> bool {
    c == 32 || (c >= 9 && c <= 13)
};

def y_skip_space(s: str, start: long) -> long {
    let i = start;
    while (i < len(s) && y_is_space(s[i])) { i = i + 1; };
    i
};

def y_parse_int(s: str, width: long) -> long? {
    let n = len(s);
    let i = y_skip_space(s, 0);
    let neg = i < n && s[i] == '-';
    if (neg || (i < n && s[i] == '+')) { i = i + 1; };
    let start = i;
    let mag = 0;
    while (i < n) {
        let c = s[i];
        if (c < '0' || c > '9') { break; };
        let d = c - '0';
        // UINT64_MAX = 1844674407370955161 * 10 + 5. If the high bit
        // is set, the previous digit already took us past the quotient.
        if (mag < 0 || mag > 1844674407370955161 ||
            (mag == 1844674407370955161 && d > 5)) { return none; };
        mag = mag * 10 + d;
        i = i + 1;
    };
    if (i == start || y_skip_space(s, i) != n) { return none; };
    y_check_magnitude(mag, neg, width)
};

def y_str_tolong(s: str) -> long? {
    y_parse_int(s, -64)
};

// ── decimal to binary64, rounded once ────────────────────────────────────
//
// The decimal D * 10^e10 is compared exactly with the midpoint between two
// neighbouring doubles. D keeps at most 800 digits: no midpoint has more
// significant ones, so a nonzero tail only has to break a tie. Dividing the
// common powers of two out leaves either side below 2^2800, that is 88 limbs
// of 32 bits.

// a = a * m + c, on n limbs (least significant first). The new limb count.
def y_dec_muladd(a: [long; 96], n: long, m: long, c: long) -> long {
    for i in 0..n {
        let v = a[i] * m + c;
        a[i] = v & 4294967295;
        c = v >>> 32;
    };
    if (c != 0) { a[n] = c; n++; };
    n
};

// a = a * 5^p5 * 2^p2.
def y_dec_scale(a: [long; 96], n: long, p5: long, p2: long) -> long {
    while (p5 >= 13) { n = y_dec_muladd(a, n, 1220703125, 0); p5 -= 13; };
    while (p5 > 0) { n = y_dec_muladd(a, n, 5, 0); p5--; };
    while (p2 >= 30) { n = y_dec_muladd(a, n, 1 << 30, 0); p2 -= 30; };
    if (p2 > 0) { n = y_dec_muladd(a, n, 1 << p2, 0); };
    n
};

// The sign of (the digits s[from:stop]) * 10^e10 less the midpoint between
// the finite double with these bits and the next one up. `count` is how many
// significant digits there are.
def y_dec_cmp(s: str, from: long, stop: long, count: long, e10: long, bits: long) -> long {
    let a: [long; 96] = [0; 96];
    let na = 0;
    let taken = 0;
    let sticky = false;
    for i in from..stop {
        let c = s[i];
        if (c >= 48 && c <= 57 && (taken > 0 || c != 48)) {
            if (taken < 800) {
                na = y_dec_muladd(a, na, 10, c - 48);
                taken++;
            } else if (c != 48) { sticky = true; break; };
        };
    };
    e10 += count - taken;
    let exp = bits >>> 52;
    let m = bits & 4503599627370495;
    if (exp == 0) { exp = 1; } else { m |= 1 << 52; };
    // the midpoint is (2m + 1) * 2^(exp - 1076)
    let b: [long; 96] = [0; 96];
    m = 2 * m + 1;
    b[0] = m & 4294967295;
    b[1] = m >>> 32;
    let nb = if (b[1] != 0) { 2 } else { 1 };
    let e2 = e10 - (exp - 1076);
    na = y_dec_scale(a, na, if (e10 > 0) { e10 } else { 0 }, if (e2 > 0) { e2 } else { 0 });
    nb = y_dec_scale(b, nb, if (e10 < 0) { -e10 } else { 0 }, if (e2 < 0) { -e2 } else { 0 });
    if (na != nb) { return if (na > nb) { 1 } else { -1 }; };
    let i = na - 1;
    while (i >= 0) {
        if (a[i] != b[i]) { return if (a[i] > b[i]) { 1 } else { -1 }; };
        i--;
    };
    if (sticky) { 1 } else { 0 }
};

// (the digits s[from:stop], where one byte may be a dot) * 10^e10, to the
// nearest double, ties to even: infinity past the range, 0.0 below it. The
// callers have checked the spelling and keep e10 far from overflow.
def y_decimal(s: str, from: long, stop: long, e10: long) -> float {
    let mant = 0;
    let count = 0;
    let kept = 0;
    let dot = false;
    for i in from..stop {
        let c = s[i];
        if (c == 46) { dot = true; }
        else {
            if (dot) { e10--; };
            if (count > 0 || c != 48) {
                count++;
                if (kept < 18) { mant = mant * 10 + (c - 48); kept++; };
            };
        };
    };
    if (count == 0 || e10 + count < -323) { return 0.0; };
    if (e10 + count > 309) { return y_bits_float(9218868437227405312); };
    let x = mant as float;
    let e = e10 + count - kept;
    // Both operands exactly representable: one operation, one rounding.
    let exact = kept == count && mant <= 9007199254740992 && e >= -22 && e <= 22;
    while (e >= 22) { x *= 1e22; e -= 22; };
    while (e <= -22) { x /= 1e22; e += 22; };
    let scale = 1.0;
    let steps = if (e < 0) { -e } else { e };
    for _ in 0..steps { scale *= 10.0; };
    if (e < 0) { x /= scale; } else { x *= scale; };
    if (exact) { return x; };
    // x is within a few units in the last place: walk to the right one.
    let bits = y_float_bits(x);
    let top = 9218868437227405311;          // the largest finite double
    if (bits > top) { bits = top; };
    while (bits <= top) {
        let d = y_dec_cmp(s, from, stop, count, e10, bits);
        if (d < 0 || (d == 0 && (bits & 1) == 0)) { break; };
        bits++;
    };
    while (bits > 0) {
        let d = y_dec_cmp(s, from, stop, count, e10, bits - 1);
        if (d > 0 || (d == 0 && (bits & 1) == 0)) { break; };
        bits--;
    };
    y_bits_float(bits)
};

// Decimal integer or fraction, with at least one digit and no exponent.
def y_str_tofloat(s: str) -> float? {
    let n = len(s);
    let i = y_skip_space(s, 0);
    let neg = i < n && s[i] == '-';
    if (neg || (i < n && s[i] == '+')) { i++; };
    let from = i;
    let dot = false;
    let digits = 0;
    while (i < n) {
        let c = s[i];
        if (c >= 48 && c <= 57) { digits++; }
        else if (c == 46 && !dot) { dot = true; }
        else { break; };
        i++;
    };
    if (digits == 0 || y_skip_space(s, i) != n) { return none; };
    let x = y_decimal(s, from, i, 0);
    if ((y_float_bits(x) >>> 52) == 2047) { return none; };
    if (neg) { some(-x) } else { some(x) }
};

// What a quote inserts into a literal of its code (types.y typeof_put): s with
// the escapes that keep it text there, and with `{` and `}` doubled in an f-string.
def y_code_text(s: str, braces: long) -> str {
    let out = "";
    for i in 0..len(s) {
        let c = s[i] as long;
        if (c == 34 || c == 39 || c == 92) { out += "\\" + s[i:i + 1]; }
        else if (c == 10) { out += "\\n"; }
        else if (c == 9) { out += "\\t"; }
        else if (c < 32 || c == 127) {
            let low = c & 15;
            out += "\\x" + chr(48 + (c >> 4)) + chr(low < 10 ? 48 + low : 87 + low);
        }
        else if (braces != 0 && (c == 123 || c == 125)) { out += s[i:i + 1] + s[i:i + 1]; }
        else { out += s[i:i + 1]; };
    };
    out
};

ndef trunc_to_long(x: float) -> long = "y_to_int";
ndef y_long_trap() -> long = "y_int_trap";
ndef y_float_bits(x: float) -> long = "y_fbits";
ndef y_bits_float(b: long) -> float = "y_bitsf";

// Shared by the numeric prelude and std.math. The comparison type is
// chosen at compile time, not by examining a value at run time.
def y_num_min(a: long, b: long) -> long { if (a < b) { a } else { b } };
def y_num_max(a: long, b: long) -> long { if (a > b) { a } else { b } };
def y_num_abs(x: long) -> long { if (x < 0) { 0 - x } else { x } };
def y_num_clamp(x: long, lo: long, hi: long) -> long {
    if (x < lo) { lo } else if (x > hi) { hi } else { x }
};

def y_num_umin(a: u64, b: u64) -> u64 { if (a < b) { a } else { b } };
def y_num_umax(a: u64, b: u64) -> u64 { if (a > b) { a } else { b } };
def y_num_uclamp(x: u64, lo: u64, hi: u64) -> u64 {
    if (x < lo) { lo } else if (x > hi) { hi } else { x }
};

// A single NaN loses. Equal numbers can differ in their bits only at
// zero: choose the negative sign for min, the positive sign for max.
def y_num_fmin(a: float, b: float) -> float {
    if (a != a) { b }
    else if (b != b) { a }
    else if (a < b) { a }
    else if (b < a) { b }
    else if (y_float_bits(a) < 0) { a } else { b }
};
def y_num_fmax(a: float, b: float) -> float {
    if (a != a) { b }
    else if (b != b) { a }
    else if (a > b) { a }
    else if (b > a) { b }
    else if (y_float_bits(a) < 0) { b } else { a }
};
def y_num_fabs(x: float) -> float {
    if (x <= 0.0) { 0.0 - x } else { x }
};
def y_num_fclamp(x: float, lo: float, hi: float) -> float {
    if (x < lo) { lo } else if (x > hi) { hi } else { x }
};

// Binary32 numeric helpers operate on zero-extended raw IEEE-754 bits so
// rt.y stays compilable by the C seed prior to a bootstrap checkpoint.
def y_f32_isnan(x: long) -> bool { (x & 0x7fffffff) > 0x7f800000 };
def y_f32_ord(x: long) -> long {
    let m = x & 0x7fffffff;
    if ((x & 0x80000000) != 0) { -1 - m } else { m }
};
def y_f32_val(x: long) -> long {
    let m = x & 0x7fffffff;
    if (m == 0) { 0 } else if ((x & 0x80000000) != 0) { 0 - m } else { m }
};
def y_num_emin(a: long, b: long) -> long {
    if (y_f32_isnan(a)) { b }
    else if (y_f32_isnan(b)) { a }
    else if (y_f32_ord(a) < y_f32_ord(b)) { a } else { b }
};
def y_num_emax(a: long, b: long) -> long {
    if (y_f32_isnan(a)) { b }
    else if (y_f32_isnan(b)) { a }
    else if (y_f32_ord(a) > y_f32_ord(b)) { a } else { b }
};
def y_num_eabs(x: long) -> long { x & 0x7fffffff };
def y_num_eclamp(x: long, lo: long, hi: long) -> long {
    if (!y_f32_isnan(x) && !y_f32_isnan(lo) && y_f32_val(x) < y_f32_val(lo)) { lo }
    else if (!y_f32_isnan(x) && !y_f32_isnan(hi) && y_f32_val(x) > y_f32_val(hi)) { hi }
    else { x }
};

// Test the discarded fraction directly, including subnormals and both zeros.
// At exponent 52 and above every finite binary64 value is integral.
def y_float_integral(x: float) -> bool {
    let bits = y_float_bits(x);
    let exp = (bits >>> 52) & 2047;
    if (exp < 1023) { return x == 0.0; };
    if (exp >= 1075) { return exp != 2047; };
    (bits & ((1 << (1075 - exp)) - 1)) == 0
};

// Check the *truncated* result: e.g. -128.5 fits i8 and -0.5 fits byte.
// At 64 bits no float lies strictly between LONG_MIN-1 and LONG_MIN.
def y_float_int_range(x: float, width: long) -> bool {
    let two63 = 9223372036854775808.0;
    if (width == -64) { return x >= 0.0 - two63 && x < two63; };
    if (width == 64) { return x > -1.0 && x < two63 * 2.0; };
    if (width > 0) { return x > -1.0 && x < ((1 << width) as float); };
    let limit = (1 << (-1 - width)) as float;
    x > -1.0 - limit && x < limit
};

// Only called after the range check. Subtracting 2^63 is exact throughout
// the high half of u64 and leaves the machine cast a signed operand.
def y_trunc_word(x: float) -> long {
    let two63 = 9223372036854775808.0;
    if (x >= two63) { trunc_to_long(x - two63) | (1 << 63) }
    else { trunc_to_long(x) }
};

def y_cast_float_int(x: float, width: long) -> long {
    if (y_float_int_range(x, width)) { return y_trunc_word(x); };
    if (width == -64) { return y_long_trap(); };
    y_eput_hstr("runtime error: float out of integer range\n");
    exit(1);
    0
};

def y_check_float_int(x: float, width: long) -> long? {
    if (y_float_int_range(x, width) && y_float_integral(x)) {
        some(y_trunc_word(x))
    } else { none }
};

// The low bit of a halved u64 is sticky: an odd original just above a
// midpoint must round up, not tie. Doubling the rounded half is exact.
def y_cast_u64_float(x: long) -> float {
    if (x >= 0) { x as float }
    else { (((x >>> 1) | (x & 1)) as float) * 2.0 }
};

def y_check_int_float(x: long, unsigned64: long) -> float? {
    if (unsigned64 != 0 && x < 0) {
        // Binary64 spacing is 2048 throughout [2^63, 2^64).
        if ((x & 2047) != 0) { return none; };
        return some(y_cast_u64_float(x));
    };
    let f = x as float;
    if (f >= 9223372036854775808.0 || trunc_to_long(f) != x) { none }
    else { some(f) }
};

// last_index_of: the last match of needle in hay, -1 when absent; an
// empty needle never matches. (index_of, split and trim are assembly:
// arch_x64.y y_str_index, y_str_split, y_str_trim.)
def y_str_lastidx(hay: str, needle: str, from: long) -> long {
    let n = len(hay);
    let m = len(needle);
    let found = -1;
    if (m > 0) {
        if (n >= m) {
            // a `from` past the end means the whole string (the two-argument
            // caller passes LONG_MAX); see str.y's twin
            let lim = from;
            if (lim > n - m) { lim = n - m; };
            let i = lim;
            let go = true;
            while (go) {
                if (i >= 0) {
                    if (found < 0) {
                        let j = 0;
                        let ok = true;
                        while (j < m) {
                            if (byte_at(hay, i + j) != byte_at(needle, j)) { ok = false; }
                            j = j + 1;
                        };
                        if (ok) { found = i; }
                    } else { go = false; };
                    i = i - 1;
                } else { go = false; };
            };
        }
    }
    found
};

// ── map lookup ──────────────────────────────────────────────────────────
// A map is {boxes, keys, vals, zidx, zzdead, zzlive} (emit_collections.y gen_maplit):
// keys in insertion order, plus -- for str, long or float keys -- zidx, an
// open-addressing index holding entry i as i+1 (0 = empty, -1 = tombstone).
// A map of up to 8 entries has no index and is scanned; the 9th insert builds
// it, and every insert after keeps it in step (y_map_note_*). Small maps delete
// in place; indexed maps mark zzdead[i] = 1b and compact when tombstones reach
// half of len(keys), preserving insertion order.
//
// y_map_find_* give the entry index of k, or len(keys) when it is absent.

def y_map_hash_long(k: long) -> long {
    let u = (k as u64) * (11400714819323198485 as u64);
    (u as long) >>> 32
};

def y_map_hash_str(k: str) -> long {
    let h: u64 = 14695981039346656037;
    let i = 0;
    let n = k.length;
    while (i < n) {
        h = (h ^ (k[i] as u64)) * (1099511628211 as u64);
        i = i + 1;
    };
    let hl = h as long;
    hl ^ (hl >>> 29)
};

def y_map_find_long(ks: [long], ix: [long], k: long) -> long {
    let n = len(ks);
    let cap = len(ix);
    let r = n;
    if (cap == 0) {
        let i = 0;
        while (i < n) {
            if (ks[i] == k) { r = i; i = n; } else { i = i + 1; };
        };
    } else {
        let mask = cap - 1;
        let s = y_map_hash_long(k) & mask;
        let e = ix[s];
        while (e != 0) {
            if (e > 0 && ks[e - 1] == k) { r = e - 1; e = 0; } else {
                s = (s + 1) & mask;
                e = ix[s];
            };
        };
    };
    r
};

def y_map_del_long(ks: [long], ix: [long], k: long) -> long {
    let n = len(ks);
    let cap = len(ix);
    if (cap == 0) {
        let i = 0;
        while (i < n) {
            if (ks[i] == k) { return i; };
            i = i + 1;
        };
        return n;
    };
    let mask = cap - 1;
    let s = y_map_hash_long(k) & mask;
    let e = ix[s];
    while (e != 0) {
        if (e > 0 && ks[e - 1] == k) {
            ix[s] = -1;
            return e - 1;
        };
        s = (s + 1) & mask;
        e = ix[s];
    };
    n
};

// A float key hashes by its bits, with -0.0 and 0.0 (equal) sharing one and a
// NaN (equal to nothing) wherever it lands: a lookup of it always misses, as the
// scan's `==` does, and every insert of it is a new entry.
def y_map_slot_float(k: float, mask: long) -> long {
    let b = y_float_bits(k);
    if (k == 0.0) { b = 0; };
    y_map_hash_long(b) & mask
};

def y_map_find_float(ks: [float], ix: [long], k: float) -> long {
    let n = len(ks);
    let cap = len(ix);
    let r = n;
    if (cap == 0) {
        let i = 0;
        while (i < n) {
            if (ks[i] == k) { r = i; i = n; } else { i = i + 1; };
        };
    } else {
        let mask = cap - 1;
        let s = y_map_slot_float(k, mask);
        let e = ix[s];
        while (e != 0) {
            if (e > 0 && ks[e - 1] == k) { r = e - 1; e = 0; } else {
                s = (s + 1) & mask;
                e = ix[s];
            };
        };
    };
    r
};

def y_map_del_float(ks: [float], ix: [long], k: float) -> long {
    let n = len(ks);
    let cap = len(ix);
    if (cap == 0) {
        let i = 0;
        while (i < n) {
            if (ks[i] == k) { return i; };
            i = i + 1;
        };
        return n;
    };
    let mask = cap - 1;
    let s = y_map_slot_float(k, mask);
    let e = ix[s];
    while (e != 0) {
        if (e > 0 && ks[e - 1] == k) {
            ix[s] = -1;
            return e - 1;
        };
        s = (s + 1) & mask;
        e = ix[s];
    };
    n
};

def y_map_find_str(ks: [str], ix: [long], k: str) -> long {
    let n = len(ks);
    let cap = len(ix);
    let r = n;
    if (cap == 0) {
        let i = 0;
        while (i < n) {
            if (ks[i] == k) { r = i; i = n; } else { i = i + 1; };
        };
    } else {
        let mask = cap - 1;
        let s = y_map_hash_str(k) & mask;
        let e = ix[s];
        while (e != 0) {
            if (e > 0 && ks[e - 1] == k) { r = e - 1; e = 0; } else {
                s = (s + 1) & mask;
                e = ix[s];
            };
        };
    };
    r
};

def y_map_del_str(ks: [str], ix: [long], k: str) -> long {
    let n = len(ks);
    let cap = len(ix);
    if (cap == 0) {
        let i = 0;
        while (i < n) {
            if (ks[i] == k) { return i; };
            i = i + 1;
        };
        return n;
    };
    let mask = cap - 1;
    let s = y_map_hash_str(k) & mask;
    let e = ix[s];
    while (e != 0) {
        if (e > 0 && ks[e - 1] == k) {
            ix[s] = -1;
            return e - 1;
        };
        s = (s + 1) & mask;
        e = ix[s];
    };
    n
};

// Sets the table to `cap` zeroed slots, in place: the map record holds the
// array's header, which never moves.
def y_map_clear(ix: [long], cap: long) -> long {
    while (len(ix) < cap) { ix += 0; };
    if (len(ix) > cap) {
        while (len(ix) > cap) { ix.remove(len(ix) - 1); };
    };
    let i = 0;
    while (i < cap) { ix[i] = 0; i = i + 1; };
    0
};

def y_map_cap_for(n: long) -> long {
    let cap = 32;
    while (cap < n * 4) { cap = cap * 2; };
    cap
};

// Entry n-1 was just pushed onto ks: index it, building or growing the table
// when the map has outgrown the scan or the table is half full.
def y_map_note_long(ks: [long], ix: [long]) -> long {
    let n = len(ks);
    let cap = len(ix);
    if (cap == 0 && n <= 8) { return 0; };
    if (cap == 0 || n * 2 > cap) {
        cap = y_map_cap_for(n);
        y_map_clear(ix, cap);
        let j = 0;
        while (j < n) {
            let s = y_map_hash_long(ks[j]) & (cap - 1);
            while (ix[s] != 0) { s = (s + 1) & (cap - 1); };
            ix[s] = j + 1;
            j = j + 1;
        };
    } else {
        let s = y_map_hash_long(ks[n - 1]) & (cap - 1);
        while (ix[s] > 0) { s = (s + 1) & (cap - 1); };
        ix[s] = n;
    };
    0
};

def y_map_note_float(ks: [float], ix: [long]) -> long {
    let n = len(ks);
    let cap = len(ix);
    if (cap == 0 && n <= 8) { return 0; };
    if (cap == 0 || n * 2 > cap) {
        cap = y_map_cap_for(n);
        y_map_clear(ix, cap);
        let j = 0;
        while (j < n) {
            let s = y_map_slot_float(ks[j], cap - 1);
            while (ix[s] != 0) { s = (s + 1) & (cap - 1); };
            ix[s] = j + 1;
            j = j + 1;
        };
    } else {
        let s = y_map_slot_float(ks[n - 1], cap - 1);
        while (ix[s] > 0) { s = (s + 1) & (cap - 1); };
        ix[s] = n;
    };
    0
};

def y_map_note_str(ks: [str], ix: [long]) -> long {
    let n = len(ks);
    let cap = len(ix);
    if (cap == 0 && n <= 8) { return 0; };
    if (cap == 0 || n * 2 > cap) {
        cap = y_map_cap_for(n);
        y_map_clear(ix, cap);
        let j = 0;
        while (j < n) {
            let s = y_map_hash_str(ks[j]) & (cap - 1);
            while (ix[s] != 0) { s = (s + 1) & (cap - 1); };
            ix[s] = j + 1;
            j = j + 1;
        };
    } else {
        let s = y_map_hash_str(ks[n - 1]) & (cap - 1);
        while (ix[s] > 0) { s = (s + 1) & (cap - 1); };
        ix[s] = n;
    };
    0
};

def y_map_reindex_long(ks: [long], ix: [long]) -> long {
    let n = len(ks);
    let cap = y_map_cap_for(n);
    y_map_clear(ix, cap);
    let j = 0;
    while (j < n) {
        let s = y_map_hash_long(ks[j]) & (cap - 1);
        while (ix[s] != 0) { s = (s + 1) & (cap - 1); };
        ix[s] = j + 1;
        j = j + 1;
    };
    0
};

def y_map_reindex_float(ks: [float], ix: [long]) -> long {
    let n = len(ks);
    let cap = y_map_cap_for(n);
    y_map_clear(ix, cap);
    let j = 0;
    while (j < n) {
        let s = y_map_slot_float(ks[j], cap - 1);
        while (ix[s] != 0) { s = (s + 1) & (cap - 1); };
        ix[s] = j + 1;
        j = j + 1;
    };
    0
};

def y_map_reindex_str(ks: [str], ix: [long]) -> long {
    let n = len(ks);
    let cap = y_map_cap_for(n);
    y_map_clear(ix, cap);
    let j = 0;
    while (j < n) {
        let s = y_map_hash_str(ks[j]) & (cap - 1);
        while (ix[s] != 0) { s = (s + 1) & (cap - 1); };
        ix[s] = j + 1;
        j = j + 1;
    };
    0
};

// range(n) = [0 .. n), empty for n <= 0.
def y_range(n: long) -> [long] {
    let out: [long] = [];
    let m = n;
    if (m < 0) { m = 0; }
    let i = 0;
    while (i < m) {
        out += i;
        i = i + 1;
    };
    out
};

// Time: clock_gettime / nanosleep, through the named syscall layer like every
// other call in this unit -- the Windows halves convert a FILETIME and a QPC
// tick into the same struct timespec, so the code above the arch module is the
// same bytes on both targets. clock_us is CLOCK_MONOTONIC microseconds, time_us
// CLOCK_REALTIME's: the wall clock, since the Unix epoch. (heap_used
// reads the allocator's own counter -- y_heap_used in arch_x64.y -- minus
// the pre-main baseline y_heap_base_set records after y_argv_init, so the
// heap copy of argv is not in the figure and an absolute number does not
// move with the length of the command line.)
// ONE timespec for the whole runtime, not one per call.
//
// The obvious spelling -- `let ts: [long; 2] = [0; 2];` inside the function --
// puts a fresh 2-element array on the arena every call, because &ts[0] needs an
// address: 56 bytes a call, measured (1000 calls = 56000, and a frame loop
// calling clock_us once a frame grows without bound).  A module-level `let` is
// allocated once, so the syscall below borrows the same two words for ever.
// Not thread-safe, and deliberately so: two threads racing here would both get
// a time within a syscall of the right one, which is what clock_gettime is for.
let CLK_TS: [long; 2] = [0; 2];
def y_clock_us() -> long {
    os_call("y_os_clock_gettime", 1, &CLK_TS[0]);
    CLK_TS[0] * 1000000 + CLK_TS[1] / 1000
};
def y_time_us() -> long {
    os_call("y_os_clock_gettime", 0, &CLK_TS[0]);
    CLK_TS[0] * 1000000 + CLK_TS[1] / 1000
};
// One code point as UTF-8 bytes appended to `out`.
def y_utf8_put(out: [byte], c: long) -> long {
    if (c < 128) { out += c as byte; }
    else {
        if (c < 2048) { out += (192 + (c >> 6)) as byte; }
        else {
            if (c < 65536) { out += (224 + (c >> 12)) as byte; }
            else {
                out += (240 + (c >> 18)) as byte;
                out += (128 + ((c >> 12) & 63)) as byte;
            };
            out += (128 + ((c >> 6) & 63)) as byte;
        };
        out += (128 + (c & 63)) as byte;
    };
    0
};
// argv() on Windows: the process has one UTF-16 command line, not an argv
// vector, so it is cut the way the C runtime cuts it. Quotes group; 2n
// backslashes before a quote are n backslashes and the quote groups, 2n+1
// are n backslashes and a literal quote; backslashes elsewhere are literal;
// the program name (the first word) takes no escapes. The two parameters are
// the Linux entry's argc/argv slots, which _start still pushes and Windows has
// no use for.
def y_argv_win(unused_a: long, unused_b: long) -> [str] {
    let n = os_call("y_os_cmdline_len");
    let cp: *byte = ptr_from(os_call("y_os_cmdline_ptr"));
    // code points
    let cs: [long] = [];
    let i = 0;
    while (i < n) {
        let u = *(cp + 2 * i) + 256 * *(cp + 2 * i + 1);
        if (u >= 55296 && u < 56320 && i + 1 < n) {
            let w = *(cp + 2 * i + 2) + 256 * *(cp + 2 * i + 3);
            if (w >= 56320 && w < 57344) {
                u = 65536 + ((u - 55296) << 10) + (w - 56320);
                i = i + 1;
            };
        };
        cs += u;
        i = i + 1;
    };
    let args: [str] = [];
    let at = 0;
    let m = len(cs);
    let cur: [byte] = [];
    // the program name
    if (at < m && cs[at] == 34) {
        at = at + 1;
        while (at < m && cs[at] != 34) { y_utf8_put(cur, cs[at]); at = at + 1; };
        if (at < m) { at = at + 1; };
    } else {
        while (at < m && cs[at] != 32 && cs[at] != 9) { y_utf8_put(cur, cs[at]); at = at + 1; };
    };
    args += from_bytes(cur);
    while (true) {
        while (at < m && (cs[at] == 32 || cs[at] == 9)) { at = at + 1; };
        if (at >= m) { break; };
        let word: [byte] = [];
        let inq = false;
        let more = true;
        while (more && at < m) {
            let c = cs[at];
            if (c == 92) {
                let k = 0;
                while (at < m && cs[at] == 92) { k = k + 1; at = at + 1; };
                if (at < m && cs[at] == 34) {
                    let h = 0;
                    while (h < k / 2) { word += 92; h = h + 1; };
                    if (k % 2 == 1) { word += 34; } else { inq = !inq; };
                    at = at + 1;
                } else {
                    let h = 0;
                    while (h < k) { word += 92; h = h + 1; };
                };
            } else if (c == 34) {
                inq = !inq;
                at = at + 1;
            } else if ((c == 32 || c == 9) && !inq) {
                more = false;
            } else {
                y_utf8_put(word, c);
                at = at + 1;
            };
        };
        args += from_bytes(word);
    };
    args
};
// wait_pid(pid): wait4 for a child (fork) -> its exit code, 128 + the
// signal that ended it, or -1 when there is no such child.
def y_wait_pid(pid: long) -> long {
    let status: [long; 1] = [0; 1];
    let r = os_call("y_os_wait4", pid, &status[0]);
    let s = status[0] & 65535;
    if (r < 0) { -1 } else if ((s & 127) == 0) {(s >> 8) & 255 } else { 128 + (s & 127) }
};
def y_sleep(ms: long) -> long {
    let m = ms;
    if (m < 0) { m = 0; }
    let ts: [long; 2] = [0; 2];
    ts[0] = m / 1000;
    ts[1] = (m % 1000) * 1000000;
    os_call("y_os_nanosleep", &ts[0])
};
// y_sleep_us(us): nanosleep in MICROSECONDS, where y_sleep takes whole
// milliseconds.  The two differ by a factor of 1000 and there is no way to
// express the smaller one with the larger one's signature, so a frame loop
// that wants a 200 us nap cannot have one.  Animation and audio loops want
// sub-millisecond pacing, so it is here rather than in every program.
//
// The nanosecond field is the remainder in microseconds times 1000; there is no
// way to ask for a fraction of a microsecond, so that is where the resolution
// stops rather than silently rounding.
def y_sleep_us(us: long) -> long {
    let u = us;
    if (u < 0) { u = 0; }
    // the same borrowed timespec the clocks above use -- see CLK_TS for why it
    // is not a local.  sleep is not reentrant with the clocks for the same
    // reason, and it does not matter: the kernel has already been handed the
    // pointer before anything else can run on this thread.
    CLK_TS[0] = u / 1000000;
    CLK_TS[1] = (u % 1000000) * 1000;
    os_call("y_os_nanosleep", &CLK_TS[0])
};

// b'...' -- Python-style byte-string repr: printable ASCII verbatim,
// quote and backslash escaped, \n \r \t as escapes, everything else
// as \xHH. Built from chr() so the embedded text stays escape-free.
def y_hex_esc(c: long) -> str {
    let d = "0123456789abcdef";
    let hi = (c / 16) % 16;
    let lo = c % 16;
    chr(92) + "x" + d[hi:hi + 1] + d[lo:lo + 1]
};
def y_bytes_repr(b: [byte]) -> str {
    let bs = chr(92);
    let out = "b" + chr(39);
    let i = 0;
    let n = len(b);
    while (i < n) {
        let c = b[i];
        if (c == 92) { out += bs + bs; }
        else if (c == 39) { out += bs + chr(39); }
        else if (c == 10) { out += bs + "n"; }
        else if (c == 13) { out += bs + "r"; }
        else if (c == 9) { out += bs + "t"; }
        else {
            if (c >= 32) {
                if (c < 127) { out += chr(c); }
                else { out += y_hex_esc(c); };
            } else {
                out += y_hex_esc(c);
            };
        };
        i = i + 1;
    };
    out + chr(39)
};

// ── big integers ───────────────────────────────────────────────────────
// A bigint is a heap record: sign, significant-limb count, and little-endian
// base-2^28 limbs. Base 2^28 keeps every schoolbook product inside a signed
// long with a wide margin and makes bit shifts
// and the low-64-bit narrowing cheap. The language's `bigint` is this exact
// object at run time; only the labels below cross that boundary, so the type
// checker can keep bigint opaque while the runtime manipulates YBig records.
type YBig = { neg: long, n: long, limbs: [long] };
type YBigPair = { q: YBig, r: YBig };

def y_bigint_zero() -> YBig {
    { neg: 0, n: 0, limbs: [] }
};

// n zero limbs.
def y_bigint_new(n: long) -> YBig {
    let limbs: [long] = [];
    let i = 0;
    while (i < n) {
        limbs += 0;
        i = i + 1;
    };
    { neg: 0, n: 0, limbs: limbs }
};

// Drop leading zero limbs (and the sign of zero).
def y_bigint_norm(b: YBig) -> YBig {
    let l: [long] = b.limbs;
    let n = len(l);
    while (n > 0 && l[n - 1] == 0) { n = n - 1; };
    b.n = n;
    if (n == 0) { b.neg = 0; };
    b
};

def y_bigint_copy_mag(a: YBig, neg: long) -> YBig {
    let out = y_bigint_new(a.n);
    let i = 0;
    while (i < a.n) {
        out.limbs[i] = a.limbs[i];
        i = i + 1;
    };
    out.n = a.n;
    out.neg = neg;
    y_bigint_norm(out)
};

def y_bigint_copy(a: YBig) -> YBig {
    y_bigint_copy_mag(a, a.neg)
};

def y_bigint_from_u64(x: long) -> YBig {
    let m = x;
    let limbs: [long] = [];
    while (m != 0) {
        limbs += m & 268435455;
        m = m >>> 28;
    };
    { neg: 0, n: len(limbs), limbs: limbs }
};

def y_bigint_from_long(v: long) -> YBig {
    if (v >= 0) { return y_bigint_from_u64(v); };
    // The wrapped negation of LONG_MIN is exactly its unsigned magnitude.
    let a = y_bigint_from_u64(0 - v);
    a.neg = 1;
    a
};

def y_bigint_mag_cmp(a: YBig, b: YBig) -> long {
    if (a.n != b.n) {
        if (a.n < b.n) { return -1; } else { return 1; };
    };
    let i = a.n - 1;
    while (i >= 0) {
        let av = a.limbs[i];
        let bv = b.limbs[i];
        if (av != bv) {
            if (av < bv) { return -1; } else { return 1; };
        };
        i = i - 1;
    };
    0
};

def y_bigint_cmp(a: YBig, b: YBig) -> long {
    if (a.neg != b.neg) {
        if (a.neg == 1) { return -1; } else { return 1; };
    };
    let c = y_bigint_mag_cmp(a, b);
    if (a.neg == 1) { return 0 - c; } else { return c; }
};

def y_bigint_mag_add(a: YBig, b: YBig) -> YBig {
    let n = a.n;
    if (b.n > n) { n = b.n; };
    let out = y_bigint_new(n + 1);
    let carry = 0;
    let i = 0;
    while (i < n) {
        let av = 0;
        if (i < a.n) { av = a.limbs[i]; };
        let bv = 0;
        if (i < b.n) { bv = b.limbs[i]; };
        let cur = av + bv + carry;
        out.limbs[i] = cur & 268435455;
        carry = cur >> 28;
        i = i + 1;
    };
    out.n = n;
    if (carry > 0) {
        out.limbs[n] = carry;
        out.n = n + 1;
    };
    y_bigint_norm(out)
};

def y_bigint_min(a: YBig, b: YBig) -> YBig {
    if (y_bigint_cmp(a, b) < 0) { a } else { b }
};
def y_bigint_max(a: YBig, b: YBig) -> YBig {
    if (y_bigint_cmp(a, b) > 0) { a } else { b }
};
def y_bigint_abs(x: YBig) -> YBig {
    // Bigint values are immutable, so the magnitude can be shared.
    if (x.neg == 0) { x } else { { ...x, neg: 0 } }
};
def y_bigint_clamp(x: YBig, lo: YBig, hi: YBig) -> YBig {
    if (y_bigint_cmp(x, lo) < 0) { lo }
    else if (y_bigint_cmp(x, hi) > 0) { hi } else { x }
};

// a - b for magnitudes a >= b.
def y_bigint_mag_sub(a: YBig, b: YBig) -> YBig {
    let out = y_bigint_new(a.n);
    let borrow = 0;
    let i = 0;
    while (i < a.n) {
        let bv = 0;
        if (i < b.n) { bv = b.limbs[i]; };
        let cur = a.limbs[i] - bv - borrow;
        if (cur < 0) {
            cur = cur + 268435456;
            borrow = 1;
        } else {
            borrow = 0;
        };
        out.limbs[i] = cur;
        i = i + 1;
    };
    out.n = a.n;
    y_bigint_norm(out)
};

def y_bigint_add(a: YBig, b: YBig) -> YBig {
    if (a.neg == 0) {
        if (b.neg == 0) { return y_bigint_mag_add(a, b); };
        let c = y_bigint_mag_cmp(a, b);
        if (c >= 0) { return y_bigint_mag_sub(a, b); };
        let r = y_bigint_mag_sub(b, a);
        r.neg = 1;
        return y_bigint_norm(r);
    };
    if (b.neg == 0) {
        let c = y_bigint_mag_cmp(b, a);
        if (c >= 0) { return y_bigint_mag_sub(b, a); };
        let r = y_bigint_mag_sub(a, b);
        r.neg = 1;
        return y_bigint_norm(r);
    };
    let r = y_bigint_mag_add(a, b);
    r.neg = 1;
    y_bigint_norm(r)
};

def y_bigint_neg(a: YBig) -> YBig {
    if (a.n == 0) { return y_bigint_zero(); };
    let r = y_bigint_copy_mag(a, a.neg);
    if (r.neg == 0) { r.neg = 1; } else { r.neg = 0; };
    r
};

def y_bigint_sub(a: YBig, b: YBig) -> YBig {
    y_bigint_add(a, y_bigint_neg(b))
};

def y_bigint_add_small(a: YBig, d: long) -> YBig {
    if (d == 0) { return y_bigint_copy(a); };
    let out = y_bigint_new(a.n + 1);
    let carry = d;
    let i = 0;
    while (i < a.n) {
        let cur = a.limbs[i] + carry;
        out.limbs[i] = cur & 268435455;
        carry = cur >> 28;
        i = i + 1;
    };
    out.n = a.n;
    if (carry > 0) {
        out.limbs[a.n] = carry;
        out.n = a.n + 1;
    };
    y_bigint_norm(out)
};

def y_bigint_mag_mul(a: YBig, b: YBig) -> YBig {
    if (a.n == 0 || b.n == 0) { return y_bigint_zero(); };
    let out = y_bigint_new(a.n + b.n + 1);
    let i = 0;
    while (i < a.n) {
        let carry = 0;
        let j = 0;
        while (j < b.n) {
            let cur = out.limbs[i + j] + a.limbs[i] * b.limbs[j] + carry;
            out.limbs[i + j] = cur & 268435455;
            carry = cur >> 28;
            j = j + 1;
        };
        out.limbs[i + b.n] = carry;
        i = i + 1;
    };
    out.n = a.n + b.n;
    y_bigint_norm(out)
};

def y_bigint_mul(a: YBig, b: YBig) -> YBig {
    let r = y_bigint_mag_mul(a, b);
    if (a.neg != b.neg) { r.neg = 1; } else { r.neg = 0; };
    y_bigint_norm(r)
};

// Shift the magnitude left by `bits` (0 <= bits <= a few thousand).
def y_bigint_mag_shl_bits(a: YBig, bits: long) -> YBig {
    if (a.n == 0 || bits <= 0) { return y_bigint_copy_mag(a, 0); };
    let limb_shift = bits / 28;
    let bit_shift = bits % 28;
    let out = y_bigint_new(a.n + limb_shift + 1);
    let i = 0;
    if (bit_shift == 0) {
        while (i < a.n) {
            out.limbs[i + limb_shift] = a.limbs[i];
            i = i + 1;
        };
    } else {
        let carry = 0;
        let mask = 268435455;
        while (i < a.n) {
            let cur = (a.limbs[i] << bit_shift) | carry;
            out.limbs[i + limb_shift] = cur & mask;
            carry = cur >> 28;
            i = i + 1;
        };
        out.limbs[a.n + limb_shift] = carry;
    };
    out.n = a.n + limb_shift + 1;
    y_bigint_norm(out)
};

def y_bigint_mag_bitlen(a: YBig) -> long {
    if (a.n == 0) { return 0; };
    let bits = (a.n - 1) * 28;
    let v = a.limbs[a.n - 1];
    while (v > 0) {
        bits = bits + 1;
        v = v >> 1;
    };
    bits
};

def y_bigint_mag_bit(a: YBig, i: long) -> long {
    let li = i / 28;
    if (li >= a.n) { return 0; };
    (a.limbs[li] >> (i % 28)) & 1
};

def y_bigint_mag_setbit(a: YBig, i: long) -> YBig {
    let li = i / 28;
    while (len(a.limbs) <= li) { a.limbs += 0; };
    a.limbs[li] = a.limbs[li] | (1 << (i % 28));
    if (li + 1 > a.n) { a.n = li + 1; };
    a
};

// Binary long division on magnitudes. The quotient and remainder are exact;
// the caller applies the signs.
def y_bigint_mag_divmod(a: YBig, b: YBig) -> YBigPair {
    let q = y_bigint_zero();
    let r = y_bigint_zero();
    let i = y_bigint_mag_bitlen(a) - 1;
    while (i >= 0) {
        r = y_bigint_mag_shl_bits(r, 1);
        if (y_bigint_mag_bit(a, i) == 1) {
            r = y_bigint_add_small(r, 1);
        };
        if (y_bigint_mag_cmp(r, b) >= 0) {
            r = y_bigint_mag_sub(r, b);
            q = y_bigint_mag_setbit(q, i);
        };
        i = i - 1;
    };
    { q: q, r: r }
};

// Divide by a small positive long, in place, returning the remainder.
def y_bigint_mag_div_small(a: YBig, d: long) -> long {
    let i = a.n - 1;
    let rem = 0;
    while (i >= 0) {
        let cur = rem * 268435456 + a.limbs[i];
        a.limbs[i] = cur / d;
        rem = cur % d;
        i = i - 1;
    };
    y_bigint_norm(a);
    rem
};

def y_bigint_div_zero() -> YBig {
    y_eput_hstr("runtime error: division by zero\n");
    exit(1);
    y_bigint_zero()
};

def y_bigint_div(a: YBig, b: YBig) -> YBig {
    if (b.n == 0) { return y_bigint_div_zero(); };
    let p = y_bigint_mag_divmod(y_bigint_copy_mag(a, 0), y_bigint_copy_mag(b, 0));
    let q = p.q;
    if (a.neg != b.neg) { q.neg = 1; } else { q.neg = 0; };
    y_bigint_norm(q)
};

def y_bigint_mod(a: YBig, b: YBig) -> YBig {
    if (b.n == 0) { return y_bigint_div_zero(); };
    let p = y_bigint_mag_divmod(y_bigint_copy_mag(a, 0), y_bigint_copy_mag(b, 0));
    let r = p.r;
    if (a.neg == 1) { r.neg = 1; } else { r.neg = 0; };
    y_bigint_norm(r)
};

def y_bigint_digit(c: byte) -> long {
    if (c >= '0' && c <= '9') { return c - '0'; };
    if (c >= 'a' && c <= 'f') { return c - 'a' + 10; };
    if (c >= 'A' && c <= 'F') { return c - 'A' + 10; };
    -1
};

// Read validated digits in groups fitting one limb. The accumulator is
// private to the parser, so multiply-add in place instead of copying it
// twice per digit. The lexer has already stripped literal separators.
def y_bigint_digits(s: str, start: long, end: long, radix: long) -> YBig {
    let out = y_bigint_zero();
    let i = start;
    let limit = 268435455 / radix;
    while (i < end) {
        let scale = 1;
        let carry = 0;
        while (i < end && scale <= limit) {
            carry = carry * radix + y_bigint_digit(s[i]);
            scale = scale * radix;
            i = i + 1;
        };
        let j = 0;
        while (j < out.n) {
            let cur = out.limbs[j] * scale + carry;
            out.limbs[j] = cur & 268435455;
            carry = cur >> 28;
            j = j + 1;
        };
        if (carry != 0) {
            out.limbs += carry;
            out.n = out.n + 1;
        };
    };
    out
};

def y_parse_bigint(s: str) -> YBig? {
    let n = len(s);
    let i = y_skip_space(s, 0);
    let neg = i < n && s[i] == '-';
    if (neg || (i < n && s[i] == '+')) { i = i + 1; };
    let start = i;
    while (i < n && s[i] >= '0' && s[i] <= '9') { i = i + 1; };
    if (i == start || y_skip_space(s, i) != n) { return none; };
    let out = y_bigint_digits(s, start, i, 10);
    if (neg && out.n != 0) { out.neg = 1; };
    some(out)
};

def y_bigint_parse(s: str) -> YBig {
    let n = len(s);
    let radix = 10;
    let start = 0;
    if (n >= 2 && byte_at(s, 0) == '0') {
        let p = byte_at(s, 1);
        if (p == 'x' || p == 'X') { radix = 16; start = 2; }
        else if (p == 'o' || p == 'O') { radix = 8; start = 2; }
        else if (p == 'b' || p == 'B') { radix = 2; start = 2; };
    };
    y_bigint_digits(s, start, n, radix)
};

def y_bigint_to_dec(a: YBig) -> str {
    if (a.n == 0) { return "0"; };
    let x = y_bigint_copy_mag(a, 0);
    let out = "";
    while (x.n > 0) {
        let r = y_bigint_mag_div_small(x, 1000000000);
        let part = r as str;
        // Every group except the most significant needs nine digits,
        // including the first remainder (the least significant group).
        if (x.n > 0 && len(part) < 9) { part = "000000000"[len(part):9] + part; };
        if (len(out) == 0) { out = part; } else { out = part + out; };
    };
    if (a.neg == 1) { out = "-" + out; };
    out
};

def y_bigint_tostr(a: YBig) -> str {
    y_bigint_to_dec(a)
};

def y_bigint_print(a: YBig) -> long {
    y_print_hstr(y_bigint_to_dec(a))
};

// Up to 64 magnitude bits starting at bit `shift`. The low word suffices
// for wrapping; the high significand is used for binary64 rounding.
def y_bigint_mag_word(a: YBig, shift: long) -> long {
    let i = shift / 28;
    if (i >= a.n) { return 0; };
    let offset = shift % 28;
    let word = a.limbs[i] >> offset;
    let used = 28 - offset;
    i = i + 1;
    while (i < a.n && used < 64) {
        word = word | (a.limbs[i] << used);
        used = used + 28;
        i = i + 1;
    };
    word
};

def y_cast_bigint_int(a: YBig, width: long) -> long {
    let x = y_bigint_mag_word(a, 0);
    if (a.neg != 0) { x = 0 - x; };
    y_wrap_int(x, width)
};

def y_check_bigint_int(a: YBig, width: long) -> long? {
    if (a.n > 3 || (a.n == 3 && a.limbs[2] >= 256)) { return none; };
    y_check_magnitude(y_bigint_mag_word(a, 0), a.neg != 0, width)
};

// Is any of the low `count` bits set? count is below the magnitude's bit length.
def y_bigint_has_low_bits(a: YBig, count: long) -> bool {
    let whole = count / 28;
    let i = 0;
    while (i < whole) {
        if (a.limbs[i] != 0) { return true; };
        i = i + 1;
    };
    (a.limbs[whole] & ((1 << (count % 28)) - 1)) != 0
};

def y_bigint_float_value(a: YBig, bits: long) -> float {
    if (bits <= 53) {
        let f = y_bigint_mag_word(a, 0) as float;
        if (a.neg != 0) { return 0.0 - f; };
        return f;
    };
    let sign = a.neg << 63;
    if (bits > 1024) { return y_bits_float(sign | (2047 << 52)); };
    let drop = bits - 53;
    let mant = y_bigint_mag_word(a, drop);
    // Round once, to nearest with ties to even. Adding the full significand
    // (including its leading one) to exponent-1 carries into the exponent
    // on rounding overflow, including the transition to infinity.
    if (y_bigint_mag_bit(a, drop - 1) != 0 &&
        ((mant & 1) != 0 || y_bigint_has_low_bits(a, drop - 1))) {
        mant = mant + 1;
    };
    y_bits_float(sign | (((bits + 1021) << 52) + mant))
};

def y_cast_bigint_float(a: YBig) -> float {
    y_bigint_float_value(a, y_bigint_mag_bitlen(a))
};

def y_check_bigint_float(a: YBig) -> float? {
    let bits = y_bigint_mag_bitlen(a);
    if (bits > 1024 || (bits > 53 && y_bigint_has_low_bits(a, bits - 53))) {
        return none;
    };
    some(y_bigint_float_value(a, bits))
};

def y_bigint_from_float(f: float) -> YBig {
    let bits = y_float_bits(f);
    let exp = (bits >>> 52) & 2047;
    if (exp == 2047) {
        y_eput_hstr("runtime error: float has no bigint value\n");
        exit(1);
        return y_bigint_zero();
    };
    if (exp < 1023) { return y_bigint_zero(); };
    let mant = (bits & 4503599627370495) + 4503599627370496;
    if (exp < 1075) { mant = mant >> (1075 - exp); };
    let mag = y_bigint_from_u64(mant);
    if (exp > 1075) { mag = y_bigint_mag_shl_bits(mag, exp - 1075); };
    mag.neg = bits >>> 63;
    mag
};

def y_check_float_bigint(f: float) -> YBig? {
    if (y_float_integral(f)) { some(y_bigint_from_float(f)) } else { none }
};


def y_mmio_stop() -> void {
    y_eput_hstr("runtime error: null, misaligned or wrapping MMIO address\n");
    exit(1);
};

// View metadata (words): outer length, array header, base element, count,
// then pairs of (dimension, row-major stride). No cached data pointer:
// an alias can resize the array between consecutive accesses.
def y_view_shape(v: *long, rank: long) -> long {
    let dims = v + 4;
    let count = *(v + 3);
    let missing = -1;
    let product = 1;
    for i in 0..rank {
        let n = *(dims + 2 * i);
        if n == -1 && missing < 0 { missing = i; }
        else if n < 0 { return 1; }
        else if n != 0 && product > 9223372036854775807 / n { return 3; }
        else { product *= n; }
    }
    if missing >= 0 {
        if !product { return 2; }
        if count % product != 0 { return 4; };
        *(dims + 2 * missing) = count / product;
    } else if product != count { return 4; }
    let stride = 1;
    let i = rank;
    while i > 0 {
        i--;
        let n = *(dims + 2 * i);
        *(dims + 2 * i + 1) = stride;
        if n != 0 && stride > 9223372036854775807 / n { return 3; }
        stride *= n;
    };
    *v = *dims;
    0
}

// Return an absolute backing index, or -1 for a padded sample. A clamped
// sample of an empty axis must trap rather than access the next row.
def y_view_sample(v: *long, y: long, x: long, pad: bool) -> long {
    let h = *v;
    let w = *(v + 6);
    if y < 0 || y >= h || x < 0 || x >= w {
        if pad || !w || !h { return -1; }
        y = min(h - 1, max(0, y));
        x = min(w - 1, max(0, x));
    };
    *(v + 2) + y * w + x
}
