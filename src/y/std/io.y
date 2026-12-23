// Borrowed byte streams. Calls operate on buf[offset:offset+count] without
// retaining it. Short transfers are normal; a negative status is an error.
// For nonempty requests, only a reader may return zero (EOF).

export {
    Reader, Writer, Error,
    CLOSED, INVALID, NO_PROGRESS, MALFORMED, LIMIT, TRUNCATED, UNLIMITED,
    error, valid_range, buffer, copy, read_exact, read_all, write_all
};

type Reader = { read: ([byte], long, long) -> long };
type Writer = { write: ([byte], long, long) -> long };

type Error = { operation: str, code: long };

const CLOSED = -9;
const INVALID = -22;
const NO_PROGRESS = -5;
const MALFORMED = -74;
// Outside the kernel error range.
const LIMIT = -4096;
const TRUNCATED = -4097;
const UNLIMITED = 9223372036854775807;

def error(operation: str, code: long) -> Error {
    { operation: operation, code: code }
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
def (dst: Writer) write_all(data: [byte]) -> Result<long, Error> {
    let n = write_range(dst, data, len(data));
    if (n < 0) { return { error: error("write", n) }; };
    { value: n }
};

/** Copy until EOF with one bounded scratch buffer. Neither end is closed. */
def copy(dst: Writer, src: Reader) -> Result<long, Error> {
    let buf: [byte] = [0; 65536];
    let total = 0;
    while (true) {
        let n = src.read(buf, 0, len(buf));
        if (n == -4) { continue; };
        if (n < 0) { return { error: error("read", n) }; };
        if (n == 0) { break; };
        if (n > len(buf)) { return { error: error("read", INVALID) }; };
        let wrote = write_range(dst, buf, n);
        if (wrote < 0) { return { error: error("write", wrote) }; };
        total += wrote;
    };
    { value: total }
};

ndef y_io_buffer(n: long) -> [byte] = "y_bytes_zero";

/** Allocate a zeroed byte buffer for a runtime-sized request. */
def buffer(n: long) -> [byte] { y_io_buffer(n) };

/** Read exactly n bytes without consuming any of the following message.
EOF before n bytes gives TRUNCATED, including EOF on the first read. */
def (src: Reader) read_exact(n: long) -> Result<[byte], Error> {
    if (n < 0) { return { error: error("read", INVALID) }; };
    let out = buffer(n);
    let offset = 0;
    while (offset < n) {
        let got = src.read(out, offset, n - offset);
        if (got == -4) { continue; };
        if (got < 0) { return { error: error("read", got) }; };
        if (got == 0) { return { error: error("read", TRUNCATED) }; };
        if (got > n - offset) { return { error: error("read", INVALID) }; };
        offset += got;
    };
    { value: out }
};

/** Materialize a stream. Consume at most max_bytes + 1 to distinguish
an exact fit from LIMIT. Errors never return partial data as success. */
def (src: Reader) read_all(max_bytes: long = 9223372036854775807) -> Result<[byte], Error> {
    if (max_bytes < 0) { return { error: error("limit", INVALID) }; };
    let buf = buffer(if (max_bytes < 65536) { max_bytes + 1 } else { 65536 });
    let out: [byte] = [];
    while (true) {
        let left = max_bytes - len(out);
        let count = if (left < len(buf)) { left + 1 } else { len(buf) };
        let n = src.read(buf, 0, count);
        if (n == -4) { continue; };
        if (n < 0) { return { error: error("read", n) }; };
        if (n == 0) { break; };
        if (n > count) { return { error: error("read", INVALID) }; };
        if (n > left) { return { error: error("read", LIMIT) }; };
        if (n == len(buf)) { out += buf; } else { out += buf[:n]; };
    };
    { value: out }
};
