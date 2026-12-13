// Borrowed byte streams. Calls operate on buf[offset:offset+count] without
// retaining it. Short transfers are normal; a negative status is an error.
// For nonempty requests, only a reader may return zero (EOF).
type Reader = { read: ([byte], long, long) -> long };
type Writer = { write: ([byte], long, long) -> long };

type Error = { operation: str, code: long };
type Err = { error: Error };
type Count = { value: long };
type Bytes = { value: [byte] };
type Text = { value: str };
type Strings = { value: [str] };
type StringsResult = Strings | Err;
type CountResult = Count | Err;
type BytesResult = Bytes | Err;
type TextResult = Text | Err;

const CLOSED = -9;
const INVALID = -22;
const NO_PROGRESS = -5;
const MALFORMED = -74;
// Outside the kernel error range.
const LIMIT = -4096;
const TRUNCATED = -4097;
const UNLIMITED = 9223372036854775807;

def error(operation: str, code: long) -> Err {
    { error: { operation: operation, code: code } }
};

/** Check a range before forming a pointer into a caller's buffer. */
def valid_range(buf: [byte], offset: long, count: long) -> bool {
    offset >= 0 && count >= 0 && offset <= len(buf) && count <= len(buf) - offset
};

// A failed write may already have transferred a prefix. Never retry the
// entire message; only the interrupted or still unwritten part.
def write_range(dst: Writer, data: [byte], count: long) -> long {
    let offset = 0;
    while (offset < count) {
        let n = dst.write(data, offset, count - offset);
        if (n == -4) { continue; };
        if (n < 0) { return n; };
        if (n == 0) { return NO_PROGRESS; };
        if (n > count - offset) { return INVALID; };
        offset += n;
    };
    offset
};

/** Write all bytes, handling short writes. Empty input does not call dst. */
def write_all(dst: Writer, data: [byte]) -> CountResult {
    let n = write_range(dst, data, len(data));
    if (n < 0) { return error("write", n); };
    let ok: Count = { value: n };
    ok
};

/** Copy until EOF with one bounded scratch buffer. Neither end is closed. */
def copy(dst: Writer, src: Reader) -> CountResult {
    let buf: [byte] = [0; 65536];
    let total = 0;
    while (true) {
        let n = src.read(buf, 0, len(buf));
        if (n == -4) { continue; };
        if (n < 0) { return error("read", n); };
        if (n == 0) { break; };
        if (n > len(buf)) { return error("read", INVALID); };
        let wrote = write_range(dst, buf, n);
        if (wrote < 0) { return error("write", wrote); };
        total += wrote;
    };
    let ok: Count = { value: total };
    ok
};

ndef y_io_buffer(n: long) -> [byte] = "y_bytes_zero";

/** Allocate a zeroed byte buffer for a runtime-sized request. */
def buffer(n: long) -> [byte] { y_io_buffer(n) };

/** Read exactly n bytes without consuming any of the following message.
EOF before n bytes gives TRUNCATED, including EOF on the first read. */
def read_exact(src: Reader, n: long) -> BytesResult {
    if (n < 0) { return error("read", INVALID); };
    let out = buffer(n);
    let offset = 0;
    while (offset < n) {
        let got = src.read(out, offset, n - offset);
        if (got == -4) { continue; };
        if (got < 0) { return error("read", got); };
        if (got == 0) { return error("read", TRUNCATED); };
        if (got > n - offset) { return error("read", INVALID); };
        offset += got;
    };
    let ok: Bytes = { value: out };
    ok
};

/** Materialize a stream. Consume at most max_bytes + 1 to distinguish
an exact fit from LIMIT. Errors never return partial data as success. */
def read_all(src: Reader, max_bytes: long = 9223372036854775807) -> BytesResult {
    if (max_bytes < 0) { return error("limit", INVALID); };
    let buf = buffer(if (max_bytes < 65536) { max_bytes + 1 } else { 65536 });
    let out: [byte] = [];
    while (true) {
        let left = max_bytes - len(out);
        let count = if (left < len(buf)) { left + 1 } else { len(buf) };
        let n = src.read(buf, 0, count);
        if (n == -4) { continue; };
        if (n < 0) { return error("read", n); };
        if (n == 0) { break; };
        if (n > count) { return error("read", INVALID); };
        if (n > left) { return error("read", LIMIT); };
        if (n == len(buf)) { out += buf; } else { out += buf[:n]; };
    };
    let ok: Bytes = { value: out };
    ok
};

/** Explicitly discard error details when only success or absence matters. */
def succeeded(result: CountResult) -> bool {
    match result { Count => true, Err => false }
};

def count_option(result: CountResult) -> long? {
    match result { Count ok => some(ok.value), Err => none }
};

def bytes_option(result: BytesResult) -> [byte]? {
    match result { Bytes ok => some(ok.value), Err => none }
};

def text_option(result: TextResult) -> str? {
    match result { Text ok => some(ok.value), Err => none }
};

def strings_option(result: StringsResult) -> [str]? {
    match result { Strings ok => some(ok.value), Err => none }
};

export { Reader, Writer, Error, Err, Count, Bytes, Text, Strings, CountResult, BytesResult, TextResult, StringsResult,
    CLOSED, INVALID, NO_PROGRESS, MALFORMED, LIMIT, TRUNCATED, UNLIMITED,
    error, valid_range, buffer, copy, read_exact, read_all, write_all,
    succeeded, count_option, bytes_option, text_option, strings_option };
