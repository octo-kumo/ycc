// std/ui/ui_uri.y -- local file paths from an XDND text/uri-list payload.
//
// Only local file URIs are kept: `file:///path`, `file://localhost/path` and
// `file:/path`. Other schemes and remote file authorities are ignored, as are
// comments and empty lines. Percent escapes are decoded as path bytes; a NUL
// or a malformed escape drops that line.
export { parse_list };

def hex_digit(c: long) -> long {
    if c >= '0' && c <= '9' { return c - '0'; }
    if c >= 'a' && c <= 'f' { return c - 'a' + 10; }
    if c >= 'A' && c <= 'F' { return c - 'A' + 10; }
    return -1;
}

def lower_byte(c: long) -> long { if c >= 'A' && c <= 'Z' { c + 32 } else { c } }

def is_space(c: long) -> bool { c == ' ' || c == '\t' || c == '\r' || c == '\n' }

// Parse one trimmed line `text[from:to]`.
def parse_one(text: str, from: long, to: long) -> str? {
    let n = to - from;
    if n < 5 { return none; }
    if text[from] != 'f' && text[from] != 'F' { return none; }
    if text[from + 1] != 'i' && text[from + 1] != 'I' { return none; }
    if text[from + 2] != 'l' && text[from + 2] != 'L' { return none; }
    if text[from + 3] != 'e' && text[from + 3] != 'E' { return none; }
    if text[from + 4] != ':' { return none; }
    let i = from + 5;
    if i + 1 < to && text[i] == '/' && text[i + 1] == '/' {
        i += 2;
        let host_at = i;
        while i < to && text[i] != '/' { i++; }
        let host_len = i - host_at;
        if host_len > 0 {
            if host_len != 9 { return none; }
            let host = "localhost";
            for k in 0..9 {
                if lower_byte(text[host_at + k] as long) != host[k] as long { return none; }
            }
            if i >= to { return none; }
        } else if i >= to {
            return none;
        };
    };
    if i >= to || text[i] != '/' { return none; }
    let path = "/";
    i += 1;
    while i < to {
        let c = text[i] as long;
        if c == '%' {
            if i + 2 >= to { return none; }
            let hi = hex_digit(text[i + 1] as long);
            let lo = hex_digit(text[i + 2] as long);
            if hi < 0 || lo < 0 { return none; }
            let v = hi * 16 + lo;
            if v == 0 { return none; }
            path += v as byte;
            i += 3;
        } else {
            if c == 0 { return none; }
            path += c as byte;
            i += 1;
        }
    }
    some(path)
}

/** The local paths in a text/uri-list document, in the order offered. */
def parse_list(text: str) -> [str] {
    let out: [str] = [];
    let n = len(text);
    let i = 0;
    while i <= n {
        let lo = i;
        while i < n && text[i] != '\n' { i++; }
        let hi = i;
        while lo < hi && is_space(text[lo] as long) { lo++; }
        while hi > lo && is_space(text[hi - 1] as long) { hi--; }
        if lo < hi && text[lo] != '#' {
            if let some(path) = parse_one(text, lo, hi) { out += path; }
        }
        i += 1;
    };
    out
}
