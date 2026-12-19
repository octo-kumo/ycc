// A document and each of its children have the same type. Numbers keep
// their original spelling even when no machine number can represent them.
import sort;

type Num = { num: str };
type Str = { s: str };
type Bool = { b: bool };
type Null = { nil: long };
type Arr = { items: [Val] };
type Object = { members: { str => Val } };
type Val = Num | Str | Bool | Null | Arr | Object;

type Document = { value: Val };
type Text = { value: str };
type Error = { message: str, start: long, end: long };
type Failure = { error: Error };
type DocumentResult = Document | Failure;
type TextResult = Text | Failure;
type DecodeError = { path: str, expected: str };
const MAX_DEPTH = 200;

export {
    Val, Num, Str, Bool, Null, Arr, Object,
    Document, Text, Error, Failure, DocumentResult, TextResult, DecodeError,
    parse, stringify, checked_stringify, pretty, escape,
    object, array, num, real, numtext, str, boolean, nul, obj, arr,
    field, index, as_str, as_long, as_float, as_bool, as_arr, as_obj, is_null,
    get_long, get_str, get_arr, same, node_count, max_depth
};

// Typed mutable storage for building a value incrementally.
def obj() -> { str => Val } { let m: { str => Val } = {}; m }
def arr() -> [Val] { let a: [Val] = []; a }

def object(o: { str => Val }) -> Val { let v: Val = { members: o }; v }
def array(a: [Val]) -> Val { let v: Val = { items: a }; v }
def numtext(t: str) -> Val { let v: Val = { num: t }; v }
def num(n: long) -> Val { numtext(n as str) }
def str(s: str) -> Val { let v: Val = { s: s }; v }
def boolean(b: bool) -> Val { let v: Val = { b: b }; v }
def nul() -> Val { let v: Val = { nil: 0 }; v }

/** Seventeen significant digits round-trip every finite binary64. The
ordinary `as str` has only six places and loses small values. */
def real(x: float) -> Val {
    let text = f"{x:.16e}";
    let e = index_of(text, "e");
    if (e < 0) { return numtext(text); };  // nonfinite; not a JSON number
    // For everyday decimals (e.g. 0.1), omit binary rounding noise only
    // when the shorter decimal still denotes the very same binary64.
    if (text[e - 1] != 48 || text[e - 2] != 48) {
        let short = f"{x:.14e}";
        let back = decimal_float(short);
        if (back != none && back! == x) {
            text = short;
            e = index_of(text, "e");
        };
    };
    let exp = (text[e + 1:] to long)!;
    let end = e;
    while (text[end - 1] == 48) { end--; };
    if (text[end - 1] == 46) { end--; };
    if (exp == 0) { return numtext(text[:end]); };
    let first = if (text[0] == 45) { 1 } else { 0 };
    if (exp >= -6 && exp <= 16) {
        let digits = text[first:first + 1];
        if (end > first + 1) { digits += text[first + 2:end]; };
        let sign = text[:first];
        let point = exp + 1;
        if (point <= 0) { return numtext(sign + "0." + "0".repeat(-point) + digits); };
        if (point >= len(digits)) { return numtext(sign + digits + "0".repeat(point - len(digits))); };
        return numtext(sign + digits[:point] + "." + digits[point:]);
    };
    numtext(text[:end] + "e" + exp as str)
};

/** A missing member is none; an explicit null is some(nul()). */
def field(o: Val, k: str) -> Val? {
    if let Object j = o { return j.members[k]; };
    none
};

def index(a: Val, i: long) -> Val? {
    if let Arr x = a {
        if (i >= 0 && i < len(x.items)) { return some(x.items[i]); };
    };
    none
};

def as_str(v: Val) -> str? {
    if let Str t = v { return some(t.s); };
    none
};

def as_bool(v: Val) -> bool? {
    if let Bool x = v { return some(x.b); };
    none
};

def as_arr(v: Val) -> [Val]? {
    if let Arr a = v { return some(a.items); };
    none
};

def as_obj(v: Val) -> { str => Val }? {
    if let Object o = v { return some(o.members); };
    none
};

def is_null(v: Val) -> bool {
    if let Null { nil: _ } = v { return true; };
    false
};

def get_long(o: Val, key: str, dflt: long) -> long {
    if let some(v) = field(o, key) {
        if let some(n) = as_long(v) { return n; };
    };
    dflt
};

def get_str(o: Val, key: str, dflt: str) -> str {
    if let some(v) = field(o, key) {
        if let Str s = v { return s.s; };
    };
    dflt
};

def get_arr(o: Val, key: str) -> [Val]? {
    if let some(v) = field(o, key) { return as_arr(v); };
    none
};

// ── Numbers ─────────────────────────────────────────────────────────────

type Cursor = { s: str, i: long, too_deep: bool };

def at(p: Cursor) -> long {
    if (p.i < len(p.s)) { byte_at(p.s, p.i) } else { -1 }
};

def digit_end(s: str, i: long) -> long {
    while (i < len(s) && s[i] >= 48 && s[i] <= 57) { i++; };
    i
};

// Return the end of a JSON number, or the complement of the first position
// where a digit was required. No per-number cursor allocation on output.
def number_end(s: str, i: long) -> long {
    if (i < len(s) && s[i] == 45) { i++; };
    if (i < len(s) && s[i] == 48) { i++; }
    else {
        let end = digit_end(s, i);
        if (end == i) { return ~i; };
        i = end;
    };
    if (i < len(s) && s[i] == 46) {
        i++;
        let end = digit_end(s, i);
        if (end == i) { return ~i; };
        i = end;
    };
    if (i < len(s) && (s[i] == 101 || s[i] == 69)) {
        i++;
        if (i < len(s) && (s[i] == 43 || s[i] == 45)) { i++; };
        let end = digit_end(s, i);
        if (end == i) { return ~i; };
        i = end;
    };
    i
};

def valid_number(s: str) -> bool { number_end(s, 0) == len(s) };

/** Only an integer spelling within the signed 64-bit range. */
def as_long(v: Val) -> long? {
    if let Num n = v {
        let s = n.num;
        if (len(s) <= 20 && valid_number(s)) { return s to long; };
    };
    none
};

def power(base: bigint, n: long) -> bigint {
    let value = 1n;
    while (n > 0) {
        if ((n & 1) != 0) { value = value * base; };
        n >>= 1;
        if (n > 0) { base = base * base; };
    };
    value
};

// With more than 53 bits of precision, convert the decimal as an exact
// rational. No binary64 rounding boundary has 800 significant decimal
// digits (even the smallest step is 2^-1075). Beyond that only whether
// the tail is nonzero matters. This bounds the cost even for big inputs.
def rounded_float(s: str, exponent: long) -> float? {
    let numerator = 0n;
    let count = 0;
    let sticky = false;
    for i in 0..len(s) {
        let c = s[i];
        if (c == 69 || c == 101) { break; };
        if (c >= 48 && c <= 57 && (count > 0 || c != 48)) {
            if (count < 800) {
                numerator = numerator * 10n + (c - 48);
                count++;
            } else if (c != 48) { sticky = true; break; };
        };
    };
    let denominator = 1n;
    let exp10 = exponent + 1 - count;
    if (exp10 > 0) { numerator = numerator * power(10n, exp10); }
    else if (exp10 < 0) { denominator = power(10n, -exp10); };
    // A lower bound on the binary exponent, leaving a guard bit, but
    // never below half a subnormal. The quotient fits in a signed long.
    let exp2 = exponent * 3322 / 1000 - 55;
    if (exp2 < -1075) { exp2 = -1075; };
    if (exp2 > 0) { denominator = denominator * power(2n, exp2); }
    else if (exp2 < 0) { numerator = numerator * power(2n, -exp2); };
    let q = ((numerator / denominator) to long)!;
    sticky = sticky || numerator != denominator * q;
    while (q >= 18014398509481984) {
        sticky = sticky || (q & 1) != 0;
        q >>= 1;
        exp2++;
    };
    let up = (q & 1) != 0 && (sticky || (q & 2) != 0);
    q >>= 1;
    exp2++;
    if (up) { q++; };
    if (q == 0 || exp2 > 971 || (exp2 == 971 && q == 9007199254740992)) { return none; };
    let value = q as float;
    // Exact power-of-two scaling, including the last subnormal step.
    while (exp2 < -32) { value /= 4294967296.0; exp2 += 32; };
    while (exp2 > 32) { value *= 4294967296.0; exp2 -= 32; };
    if (exp2 < 0) { value /= (1 << -exp2) as float; } else { value *= (1 << exp2) as float; };
    some(value)
};

def decimal_float(s: str) -> float? {
    let neg = s[0] == 45;
    let i = if (neg) { 1 } else { 0 };
    let dot = false;
    let exponent = 0;
    let count = 0;
    let mant = 0;
    while (i < len(s)) {
        let c = s[i];
        if (c == 69 || c == 101) { break; };
        if (c == 46) { dot = true; }
        else {
            if (dot) { exponent--; };
            if (c != 48 || count > 0) {
                if (count < 16) { mant = mant * 10 + (c - 48); };
                count++;
            };
        };
        i++;
    };
    if (count == 0) {
        if (neg) { return some(-1.0 * 0.0); };
        return some(0.0);
    };
    if (i < len(s)) {
        i++;
        let minus = s[i] == 45;
        if (minus || s[i] == 43) { i++; };
        let e = 0;
        while (i < len(s) && e <= len(s) + 324) { e = e * 10 + (s[i] - 48); i++; };
        if (minus) { exponent -= e; } else { exponent += e; };
    };
    let scientific = exponent + count - 1;
    if (scientific > 308 || scientific < -324) { return none; };
    let value = 0.0;
    // Both operands exactly representable: one floating operation, one rounding.
    if (count <= 16 && mant <= 9007199254740992 && exponent >= -22 && exponent <= 22) {
        let scale = 1.0;
        let steps = if (exponent < 0) { -exponent } else { exponent };
        for _ in 0..steps { scale *= 10.0; };
        value = mant as float;
        if (exponent < 0) { value /= scale; } else { value *= scale; };
    } else {
        let rounded = rounded_float(s, scientific);
        if (rounded == none) { return none; };
        value = rounded!;
    };
    if (neg) { value = -value; };
    some(value)
};

/** Finite binary64, including exponent notation. Reject overflow and
nonzero numbers that underflow to zero rather than silently changing them. */
def as_float(v: Val) -> float? {
    if let Num n = v {
        if (valid_number(n.num)) { return decimal_float(n.num); };
    };
    none
};

// ── Strings ─────────────────────────────────────────────────────────────

// Width of a raw UTF-8 scalar, rejecting overlong forms, surrogates and
// values outside Unicode. Caller has already handled ASCII.
def utf8_width(s: str, i: long, first: long) -> long {
    let width = if (first >= 194 && first < 224) { 2 }
        else if (first >= 224 && first < 240) { 3 }
        else if (first >= 240 && first <= 244) { 4 } else { 0 };
    if (width == 0 || width > len(s) - i) { return 0; };
    let second = byte_at(s, i + 1);
    if ((first == 224 && second < 160) || (first == 237 && second >= 160) ||
        (first == 240 && second < 144) || (first == 244 && second >= 144)) { return 0; };
    for j in 1..width {
        let c = byte_at(s, i + j);
        if (c < 128 || c >= 192) { return 0; };
    };
    width
};

def hex4(p: Cursor) -> long {
    let value = 0;
    for _ in 0..4 {
        let c = at(p);
        value *= 16;
        if (c >= 48 && c <= 57) { value += c - 48; }
        else if (c >= 97 && c <= 102) { value += c - 87; }
        else if (c >= 65 && c <= 70) { value += c - 55; }
        else { return -1; };
        p.i++;
    };
    value
};

def unicode_escape(p: Cursor, out: [byte]) -> bool {
    let cp = hex4(p);
    if (cp < 0) { return false; };
    if (cp >= 55296 && cp < 56320) {
        if (at(p) != 92) { return false; };
        p.i++;
        if (at(p) != 117) { return false; };
        p.i++;
        let low = hex4(p);
        if (low < 0) { return false; };
        if (low < 56320 || low >= 57344) { p.i -= 4; return false; };
        cp = 65536 + (cp - 55296) * 1024 + (low - 56320);
    } else if (cp >= 56320 && cp < 57344) { p.i -= 4; return false; };
    if (cp < 128) { out += cp as byte; }
    else {
        if (cp < 2048) { out += (192 + (cp / 64)) as byte; }
        else {
            if (cp < 65536) { out += (224 + (cp / 4096)) as byte; }
            else {
                out += (240 + (cp / 262144)) as byte;
                out += (128 + ((cp / 4096) % 64)) as byte;
            };
            out += (128 + ((cp / 64) % 64)) as byte;
        };
        out += (128 + (cp % 64)) as byte;
    };
    true
};

// Most strings are unescaped: scan for validation but build no byte buffer
// until the first escape. Keep the cursor on the offending byte on failure.
def read_string(p: Cursor) -> str? {
    p.i++;
    let start = p.i;
    let out: [byte]? = none;
    while (p.i < len(p.s)) {
        let c = byte_at(p.s, p.i);
        if (c == 34) {
            let end = p.i;
            p.i++;
            if (out == none) { return some(p.s[start:end]); };
            let b = out!;
            for j in start..end { b += byte_at(p.s, j) as byte; };
            return some(from_bytes(b));
        };
        if (c < 32) { return none; };
        if (c == 92) {
            if (out == none) { let b: [byte] = []; out = some(b); };
            let b = out!;
            for j in start..p.i { b += byte_at(p.s, j) as byte; };
            p.i++;
            let e = at(p);
            if (e == 34 || e == 92 || e == 47) { b += e as byte; }
            else if (e == 98) { b += 8; }
            else if (e == 102) { b += 12; }
            else if (e == 110) { b += 10; }
            else if (e == 114) { b += 13; }
            else if (e == 116) { b += 9; }
            else if (e != 117) { return none; };
            p.i++;
            if (e == 117 && !unicode_escape(p, b)) { return none; };
            start = p.i;
        } else if (c >= 128) {
            let width = utf8_width(p.s, p.i, c);
            if (width == 0) { return none; };
            p.i += width;
        } else { p.i++; };
    };
    none
};

// ── Parsing ─────────────────────────────────────────────────────────────

def ws(p: Cursor) -> void {
    while (p.i < len(p.s)) {
        let c = byte_at(p.s, p.i);
        if (c != 32 && c != 9 && c != 10 && c != 13) { break; };
        p.i++;
    };
};

def literal(p: Cursor, t: str) -> bool {
    for k in 0..len(t) {
        if (at(p) != byte_at(t, k)) { return false; };
        p.i++;
    };
    true
};

def read_value(p: Cursor, depth: long) -> Val? {
    let c = at(p);
    if (c == 34) {
        if let some(t) = read_string(p) { return some(str(t)); };
    } else if (c == 123 || c == 91) {
        if (depth >= MAX_DEPTH) { p.too_deep = true; return none; };
        p.i++;
        ws(p);
        if (c == 123) {
            let m = obj();
            if (at(p) != 125) {
                while (true) {
                    if (at(p) != 34) { return none; };
                    let k = read_string(p);
                    if (k == none) { return none; };
                    ws(p);
                    if (at(p) != 58) { return none; };
                    p.i++;
                    ws(p);
                    let v = self(p, depth + 1);
                    if (v == none) { return none; };
                    m[k!] = v!;
                    ws(p);
                    if (at(p) == 125) { break; };
                    if (at(p) != 44) { return none; };
                    p.i++;
                    ws(p);
                };
            };
            p.i++;
            return some(object(m));
        };
        let a = arr();
        if (at(p) != 93) {
            while (true) {
                let v = self(p, depth + 1);
                if (v == none) { return none; };
                a += v!;
                ws(p);
                if (at(p) == 93) { break; };
                if (at(p) != 44) { return none; };
                p.i++;
                ws(p);
            };
        };
        p.i++;
        return some(array(a));
    } else if (c == 116 && literal(p, "true")) { return some(boolean(true)); }
    else if (c == 102 && literal(p, "false")) { return some(boolean(false)); }
    else if (c == 110 && literal(p, "null")) { return some(nul()); }
    else if (c == 45 || (c >= 48 && c <= 57)) {
        let start = p.i;
        let end = number_end(p.s, start);
        if (end < 0) { p.i = ~end; return none; };
        p.i = end;
        return some(numtext(p.s[start:end]));
    };
    none
};

def failure(message: str, start: long, end: long) -> Failure {
    { error: { message: message, start: start, end: end } }
};

/** Parse exactly one value. Error offsets are zero-based byte positions;
end is exclusive. At EOF the range is empty. Limits apply before parsing. */
def parse(s: str, max_bytes: long = 9223372036854775807) -> DocumentResult {
    if (max_bytes < 0) { return failure("negative byte limit", 0, 0); };
    if (len(s) > max_bytes) { return failure("input exceeds " + max_bytes as str + " bytes", max_bytes, len(s)); };
    let p = { s: s, i: 0, too_deep: false };
    ws(p);
    if (p.i == len(s)) { return failure("empty document", p.i, p.i); };
    let prefix = "unexpected ";
    if let some(v) = read_value(p, 0) {
        ws(p);
        if (p.i == len(s)) { let doc: Document = { value: v }; return doc; };
        prefix = "trailing ";
    };
    if (p.too_deep) { return failure("nesting limit exceeded", p.i, p.i + 1); };
    if (p.i == len(s)) { return failure(prefix + "end of input", p.i, p.i); };
    let c = at(p);
    let description = if (c >= 32 && c < 127) { "'" + chr(c) + "'" } else { "byte " + c as str };
    failure(prefix + description, p.i, p.i + 1)
};

// ── Encoding ────────────────────────────────────────────────────────────

// The compiler's AST exporter escapes syntax but carries non-UTF-8 bytes
// losslessly. A JSON document instead requires valid UTF-8.
def escape(s: str) -> str { escaped(s, false) };

def escaped(s: str, replace_invalid: bool) -> str {
    let out = "";
    let start = 0;
    let i = 0;
    while (i < len(s)) {
        let c = byte_at(s, i);
        if (c >= 32 && c != 34 && c != 92) {
            if (c < 128 || !replace_invalid) { i++; continue; };
            let width = utf8_width(s, i, c);
            if (width != 0) { i += width; continue; };
        };
        if (start < i) { out += s[start:i]; };
        if (c == 34) { out += "\\\""; }
        else if (c == 92) { out += "\\\\"; }
        else if (c == 8) { out += "\\b"; }
        else if (c == 9) { out += "\\t"; }
        else if (c == 10) { out += "\\n"; }
        else if (c == 12) { out += "\\f"; }
        else if (c == 13) { out += "\\r"; }
        else if (c < 32) {
            let hex = "0123456789abcdef";
            out += "\\u00" + chr(hex[c / 16]) + chr(hex[c % 16]);
        } else { out += "\\ufffd"; };
        i++;
        start = i;
    };
    if (start == 0) { return s; };
    if (start < i) { out += s[start:i]; };
    out
};

type Writer = { parts: [str], width: long, sorted: bool, checked: bool };

def line(w: Writer, depth: long) -> void {
    if (w.width >= 0) {
        w.parts += "\n";
        if (w.width != 0 && depth > 0) { w.parts += " ".repeat(depth * w.width); };
    };
};

def quoted(w: Writer, s: str) -> Failure? {
    if (w.checked) {
        let i = 0;
        while (i < len(s)) {
            let c = byte_at(s, i);
            if (c < 128) { i++; }
            else {
                let width = utf8_width(s, i, c);
                if (width == 0) { return some(failure("invalid UTF-8", i, i + 1)); };
                i += width;
            };
        };
    };
    w.parts += "\"";
    w.parts += escaped(s, !w.checked);
    w.parts += "\"";
    none
};

// One traversal for both compact and pretty output. Never emit a raw
// invalid number or an unquoted depth marker into a JSON document.
def write_value(w: Writer, v: Val, depth: long) -> Failure? {
    if let Str t = v { return quoted(w, t.s); };
    if let Num n = v {
        if (valid_number(n.num)) { w.parts += n.num; }
        else if (w.checked) { return some(failure("invalid JSON number", 0, len(n.num))); }
        else { w.parts += "null"; };
        return none;
    };
    if let Bool b = v {
        if (b.b) { w.parts += "true"; } else { w.parts += "false"; };
        return none;
    };
    if (is_null(v)) { w.parts += "null"; return none; };
    if (depth >= MAX_DEPTH) {
        if (w.checked) { return some(failure("nesting limit exceeded", 0, 0)); };
        w.parts += "null";
        return none;
    };
    if let Arr a = v {
        w.parts += "[";
        for i in 0..len(a.items) {
            if (i > 0) { w.parts += ","; };
            line(w, depth + 1);
            let err = self(w, a.items[i], depth + 1);
            if (err != none) { return err; };
        };
        if (len(a.items) > 0) { line(w, depth); };
        w.parts += "]";
    };
    if let Object o = v {
        w.parts += "{";
        let ks = keys(o.members);
        if (w.sorted) { ks = sort.sort_str(ks); };
        for i in 0..len(ks) {
            if (i > 0) { w.parts += ","; };
            line(w, depth + 1);
            let key_err = quoted(w, ks[i]);
            if (key_err != none) { return key_err; };
            if (w.width >= 0) { w.parts += ": "; } else { w.parts += ":"; };
            let err = self(w, o.members[ks[i]]!, depth + 1);
            if (err != none) { return err; };
        };
        if (len(ks) > 0) { line(w, depth); };
        w.parts += "}";
    };
    none
};

/** Compact JSON, preserving object insertion order and number text. Invalid
numbers and over-depth subtrees become null; malformed UTF-8 becomes U+FFFD.
Use checked_stringify to reject those programmatically constructed values. */
def stringify(v: Val) -> str {
    let w: Writer = { parts: [], width: -1, sorted: false, checked: false };
    write_value(w, v, 0);
    "".join(w.parts)
};

def pretty(v: Val, indent: long, sorted: bool) -> str {
    let w: Writer = { parts: [], width: indent, sorted: sorted, checked: false };
    write_value(w, v, 0);
    "".join(w.parts)
};

/** Report malformed values rather than substituting. Ranges refer to the
invalid number or string; structural errors have no source bytes. */
def checked_stringify(v: Val) -> TextResult {
    let w: Writer = { parts: [], width: -1, sorted: false, checked: true };
    if let some(err) = write_value(w, v, 0) { return err; };
    let text: Text = { value: "".join(w.parts) };
    text
};

// ── Structural operations ───────────────────────────────────────────────

def equal(a: Val, b: Val, depth: long) -> bool {
    if let Num n = a { if let Num m = b { return n.num == m.num; }; };
    if let Str s = a { if let Str t = b { return s.s == t.s; }; };
    if let Bool x = a { if let Bool y = b { return x.b == y.b; }; };
    if (is_null(a)) { return is_null(b); };
    if (depth >= MAX_DEPTH) { return false; };
    if let Arr x = a {
        if let Arr y = b {
            if (len(x.items) != len(y.items)) { return false; };
            for i in 0..len(x.items) {
                if (!self(x.items[i], y.items[i], depth + 1)) { return false; };
            };
            return true;
        };
    };
    if let Object x = a {
        if let Object y = b {
            let ks = keys(x.members);
            if (len(ks) != len(y.members)) { return false; };
            foreach (k in ks) {
                let hit = y.members[k];
                if (hit == none || !self(x.members[k]!, hit!, depth + 1)) { return false; };
            };
            return true;
        };
    };
    false
};

/** Structural comparison; key order is immaterial, number spelling is not. */
def same(a: Val, b: Val) -> bool { equal(a, b, 0) };

def measure(v: Val, depth: long, count: bool) -> long {
    let result = 0;
    if (depth < MAX_DEPTH) {
        if let Arr a = v {
            foreach (item in a.items) {
                let child = self(item, depth + 1, count);
                if (count) { result += child; } else if (child > result) { result = child; };
            };
        };
        if let Object o = v {
            foreach (k in keys(o.members)) {
                let child = self(o.members[k]!, depth + 1, count);
                if (count) { result += child; } else if (child > result) { result = child; };
            };
        };
    };
    result + 1
};

def node_count(v: Val) -> long { measure(v, 0, true) };
def max_depth(v: Val) -> long { measure(v, 0, false) };
