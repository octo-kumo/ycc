// Files and directories. A File owns one descriptor; readers and writers
// borrow it. Close invalidates existing borrowers as well as the owner.
import io;
import path;
import sort;

type File = { fd: long };
type Opened = { value: File };
type OpenResult = Opened | io.Err;

const START = 0;
const CURRENT = 1;
const END = 2;
const AT_CWD = -100;
const CLOEXEC = 524288;

// One internal convention for operations with no success payload.
def failure(operation: str, code: long) -> io.Error? {
    if (code < 0) {
        let err: io.Error = { operation: operation, code: code };
        return some(err);
    };
    none
};

def open_flags(how: str) -> long {
    let plus = how.ends_with("+");
    let base = if (plus) { how[:len(how) - 1] } else { how };
    let rw = if (plus) { 2 } else { 1 };
    if (base == "r") { if (plus) { 2 } else { 0 } }
    else if (base == "w") { rw + 64 + 512 }
    else if (base == "a") { rw + 64 + 1024 }
    else if (base == "x") { rw + 64 + 128 }
    else { -1 }
};

/** Open for reading by default. w truncates, a appends, x requires a new
file. Add + for both directions. mode only applies when creating a file. */
def open(name: str, how: str = "r", mode: long = 0o644) -> OpenResult {
    let flags = open_flags(how);
    if (flags < 0 || name.contains("\x00")) { return io.error("open", io.INVALID); };
    let fd = os_call("y_os_openat", AT_CWD, name, len(name), flags + CLOEXEC, mode);
    if (fd < 0) { return io.error("open", fd); };
    let result: Opened = { value: { fd: fd } };
    result
};

/** Create or truncate a file for writing. */
def create(name: str, mode: long = 0o644) -> OpenResult { open(name, "w", mode) };

/** Create a file only if no file already exists with that name. */
def create_new(name: str, mode: long = 0o644) -> OpenResult { open(name, "x", mode) };

/** Open for appending without truncation; create the file if missing. */
def open_append(name: str, mode: long = 0o644) -> OpenResult { open(name, "a", mode) };

/** Open an existing file for both reading and writing, without truncation. */
def open_update(name: str) -> OpenResult { open(name, "r+") };

/** Transfer ownership of an OS descriptor to a file. */
def from_fd(fd: long) -> File { { fd: fd } };

/** Close once, even when the OS reports an error. Subsequent calls succeed. */
def close(file: File) -> io.Error? {
    let fd = file.fd;
    if (fd < 0) { return none; };
    file.fd = -1;
    failure("close", os_call("y_os_close", fd))
};

/** Move relative to START, CURRENT or END. Return the resulting offset. */
def seek(file: File, offset: long, origin: long = 0) -> io.CountResult {
    if (file.fd < 0) { return io.error("seek", io.CLOSED); };
    if (origin < START || origin > END) { return io.error("seek", io.INVALID); };
    let pos = os_call("y_os_lseek", file.fd, offset, origin);
    if (pos < 0) { return io.error("seek", pos); };
    let ok: io.Count = { value: pos };
    ok
};

// A short transfer is valid on every target. Cap the count for runtimes
// whose OS calls accept only a 32-bit length.
def read_into(file: File, buf: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (file.fd < 0) { return io.CLOSED; };
    let n = if (count > 65536) { 65536 } else { count };
    let got = os_call("y_os_read", file.fd, &buf[offset], n);
    while (got == -4) { got = os_call("y_os_read", file.fd, &buf[offset], n); };
    got
};

def write_from(file: File, buf: [byte], offset: long, count: long) -> long {
    if (!io.valid_range(buf, offset, count)) { return io.INVALID; };
    if (count == 0) { return 0; };
    if (file.fd < 0) { return io.CLOSED; };
    let n = if (count > 65536) { 65536 } else { count };
    let wrote = os_call("y_os_write", file.fd, &buf[offset], n);
    while (wrote == -4) { wrote = os_call("y_os_write", file.fd, &buf[offset], n); };
    if (wrote == 0) { io.NO_PROGRESS } else { wrote }
};

def reader(file: File) -> io.Reader {
    def take(buf: [byte], offset: long, count: long) -> long {
        read_into(file, buf, offset, count)
    };
    { read: take }
};

def writer(file: File) -> io.Writer {
    def put(buf: [byte], offset: long, count: long) -> long {
        write_from(file, buf, offset, count)
    };
    { write: put }
};

/** Unbuffered standard streams. Do not mix stdin with buffered readline. */
def stdin() -> io.Reader { reader(from_fd(0)) };
def stdout() -> io.Writer { writer(from_fd(1)) };
def stderr() -> io.Writer { writer(from_fd(2)) };

// Direct transfers are also usable under checked lifetimes: unlike a stream
// callback, a syscall's effects are known to the compiler.
def read_all(file: File, max_bytes: long = 9223372036854775807) -> io.BytesResult {
    if (max_bytes < 0) { return io.error("limit", io.INVALID); };
    let buf = io.buffer(if (max_bytes < 65536) { max_bytes + 1 } else { 65536 });
    let out: [byte] = [];
    while (true) {
        let left = max_bytes - len(out);
        let count = if (left < len(buf)) { left + 1 } else { len(buf) };
        let n = read_into(file, buf, 0, count);
        if (n < 0) { return io.error("read", n); };
        if (n == 0) { break; };
        if (n > left) { return io.error("read", io.LIMIT); };
        if (n == len(buf)) { out += buf; } else { out += buf[:n]; };
    };
    let ok: io.Bytes = { value: out };
    ok
};

def write_all(file: File, data: [byte]) -> io.CountResult {
    let offset = 0;
    while (offset < len(data)) {
        let n = write_from(file, data, offset, len(data) - offset);
        if (n < 0) { return io.error("write", n); };
        offset += n;
    };
    let ok: io.Count = { value: offset };
    ok
};

// Whole files: report the first failing operation, including a failed close.
/** Read all bytes, subject to an optional nonnegative size limit. */
def read(name: str, max_bytes: long = 9223372036854775807) -> io.BytesResult {
    if (max_bytes < 0) { return io.error("limit", io.INVALID); };
    if (is_dir(name)) { return io.error("open", -21); };
    match open(name) {
        io.Err err => { return err; },
        Opened ok => {
            let result = read_all(ok.value, max_bytes);
            let closed = close(ok.value);
            match result {
                io.Err err => { return err; },
                io.Bytes => {
                    if let some(e) = closed { return io.error(e.operation, e.code); };
                }
            };
            result
        }
    }
};

def read_text(name: str, max_bytes: long = 9223372036854775807) -> io.TextResult {
    match read(name, max_bytes) {
        io.Err err => { return err; },
        io.Bytes data => {
            let text: io.Text = { value: from_bytes(data.value) };
            let result: io.TextResult = text;
            result
        }
    }
};

def read_lines(name: str, max_bytes: long = 9223372036854775807) -> io.StringsResult {
    match read_text(name, max_bytes) {
        io.Err err => { return err; },
        io.Text text => {
            let lines: io.Strings = { value: text.value.lines() };
            let result: io.StringsResult = lines;
            result
        }
    }
};

// Pass a string straight to the runtime. Only a short write needs a byte
// buffer, and then only for the remaining suffix.
def put_text(file: File, text: str) -> io.CountResult {
    let n = len(text);
    if (n > 0) {
        let size = if (n > 2147483647) { 2147483647 } else { n };
        let wrote = os_call("y_os_write", file.fd, text, size);
        while (wrote == -4) { wrote = os_call("y_os_write", file.fd, text, size); };
        if (wrote < 0) { return io.error("write", wrote); };
        if (wrote == 0) { return io.error("write", io.NO_PROGRESS); };
        if (wrote < n) {
            match write_all(file, bytes(text[wrote:])) {
                io.Err err => { return err; },
                io.Count => { }
            };
        };
    };
    let ok: io.Count = { value: n };
    ok
};

def store(name: str, how: str, mode: long, data: [byte]?, text: str) -> io.CountResult {
    let permissions = if (mode < 0) { 0o644 } else { mode };
    match open(name, how, permissions) {
        io.Err err => { return err; },
        Opened ok => {
            let result = if (data == none) { put_text(ok.value, text) } else { write_all(ok.value, data!) };
            let closed = close(ok.value);
            match result {
                io.Err err => { return err; },
                io.Count => {
                    if let some(e) = closed { return io.error(e.operation, e.code); };
                    if (mode >= 0 && (is_file(name) || !exists(name))) {
                        if let some(e) = set_mode(name, mode) { return io.error(e.operation, e.code); };
                    };
                }
            };
            result
        }
    }
};

def write(name: str, data: [byte], mode: long = -1) -> io.CountResult {
    store(name, "w", mode, some(data), "")
};

def write_text(name: str, text: str, mode: long = -1) -> io.CountResult {
    store(name, "w", mode, none, text)
};

def append(name: str, data: [byte]) -> io.CountResult { store(name, "a", -1, some(data), "") };
def append_text(name: str, text: str) -> io.CountResult { store(name, "a", -1, none, text) };

/** Read the source before truncating the destination, including for aliases. */
def copy(from: str, to: str) -> io.CountResult {
    match read(from) {
        io.Err err => { return err; },
        io.Bytes data => write(to, data.value)
    }
};

// Metadata and directories. Metadata calls follow symlinks by default.
def mode_of(name: str, follow: bool) -> long {
    if (name.contains("\x00")) { return io.INVALID; };
    let st: [long; 18] = [0; 18];
    let flags = if (follow) { 0 } else { 256 };
    let status = os_call("y_os_stat", AT_CWD, name, len(name), &st[0], flags);
    if (status < 0) { status } else { st[3] & 4294967295 }
};

def mode(name: str, follow: bool = true) -> io.CountResult {
    let bits = mode_of(name, follow);
    if (bits < 0) { return io.error("stat", bits); };
    let ok: io.Count = { value: bits };
    ok
};

def exists(name: str, follow: bool = true) -> bool { mode_of(name, follow) >= 0 };
def is_file(name: str) -> bool { (mode_of(name, true) & 61440) == 32768 };
def is_dir(name: str, follow: bool = true) -> bool { (mode_of(name, follow) & 61440) == 16384 };

def size(name: str) -> io.CountResult {
    if (name.contains("\x00")) { return io.error("stat", io.INVALID); };
    let st: [long; 18] = [0; 18];
    let status = os_call("y_os_stat", AT_CWD, name, len(name), &st[0], 0);
    if (status < 0) { return io.error("stat", status); };
    let ok: io.Count = { value: st[6] };
    ok
};

def set_mode(name: str, bits: long) -> io.Error? {
    if (name.contains("\x00")) { return failure("set_mode", io.INVALID); };
    failure("set_mode", os_call("y_os_set_mode", name, len(name), bits))
};

def rename(from: str, to: str) -> io.Error? {
    if (from.contains("\x00") || to.contains("\x00")) { return failure("rename", io.INVALID); };
    failure("rename", os_call("y_os_rename", from, len(from), to, len(to)))
};

def remove_file(name: str) -> io.Error? {
    if (name.contains("\x00")) { return failure("remove_file", io.INVALID); };
    failure("remove_file", os_call("y_os_unlink", name, len(name), 0))
};

def remove_dir(name: str) -> io.Error? {
    if (name.contains("\x00")) { return failure("remove_dir", io.INVALID); };
    failure("remove_dir", os_call("y_os_unlink", name, len(name), 1))
};

/** Remove a file or a directory tree. Do not follow a symlink to a directory. */
def remove_all(name: str) -> io.Error? {
    if (!is_dir(name, false)) { return remove_file(name); };
    match list_dir(name) {
        io.Err err => { return some(err.error); },
        io.Strings names => {
            foreach (child in names.value) {
                let err = self(path.join(name, child));
                if (err != none) { return err; };
            };
        }
    };
    remove_dir(name)
};

def make_dir(name: str, mode: long = 0o755) -> io.Error? {
    if (name.contains("\x00")) { return failure("make_dir", io.INVALID); };
    failure("make_dir", os_call("y_os_mkdir", name, len(name), mode))
};

/** Create missing parent directories. Concurrent creation is not an error. */
def make_dirs(name: str, mode: long = 0o755) -> io.Error? {
    if (name.contains("\x00")) { return failure("make_dir", io.INVALID); };
    if (is_dir(name)) { return none; };
    let cut = name.last_index_of("/");
    if (cut > 0) {
        let err = self(name[:cut], mode);
        if (err != none) { return err; };
    };
    let err = make_dir(name, mode);
    if (err != none && is_dir(name)) { return none; };
    err
};

/** The names in a directory, sorted, without . and .. . Each invocation
owns its own scratch buffer, including concurrent or nested traversals. */
def list_dir(name: str) -> io.StringsResult {
    if (name.contains("\x00")) { return io.error("open", io.INVALID); };
    let fd = os_call("y_os_openat", AT_CWD, name, len(name), 65536 + CLOEXEC, 0);
    if (fd < 0) { return io.error("open", fd); };
    let names: [str] = [];
    let buf: [byte; 4096] = [0; 4096];
    let first = 1;
    while (true) {
        // Leave room for the last 8-byte store of a NUL-terminated name.
        let k = os_call("y_os_list", fd, &buf[0], len(buf) - 8, first);
        first = 0;
        if (k < 0) { os_call("y_os_close", fd); return io.error("list_dir", k); };
        if (k == 0) { break; };
        let off = 0;
        while (off < k) {
            let end = off;
            while (buf[end] != 0) { end += 1; };
            names += from_bytes(buf[off:end]);
            off = end + 1;
        };
    };
    let closed = os_call("y_os_close", fd);
    if (closed < 0) { return io.error("close", closed); };
    let ok: io.Strings = { value: sort.sort_str(names) };
    ok
};

/** Explicitly discard details when treating an error as absence. */
def file_option(result: OpenResult) -> File? {
    match result { Opened ok => some(ok.value), io.Err => none }
};

export { File, Opened, OpenResult, START, CURRENT, END,
    open, create, create_new, open_append, open_update, from_fd, close, seek,
    reader, writer, read_into, write_from, read_all, write_all,
    stdin, stdout, stderr, read, read_text, read_lines, write, write_text,
    append, append_text, copy, exists, is_file, is_dir, size, mode, set_mode,
    rename, remove_file, remove_dir, remove_all, make_dir, make_dirs, list_dir,
    file_option };

type Space = { total: long, used: long, avail: long };
type SpaceInfo = { value: Space };
type SpaceResult = SpaceInfo | io.Err;

/** Convert block counters to bytes after checking their ranges. */
def space_from_blocks(unit: long, blocks: long, free: long, avail: long) -> SpaceResult {
    if (unit <= 0 || blocks < 0 || free < 0 || free > blocks || avail < 0 || avail > blocks) {
        return io.error("space", io.INVALID);
    };
    if (blocks > 9223372036854775807 / unit) { return io.error("space", -75); };
    let result: SpaceInfo = { value: { total: blocks * unit, used: (blocks - free) * unit, avail: avail * unit } };
    result
};

// Bind the named os_call primitive directly so the bootstrap seed can
// compile this unit before its intrinsic allowlist is regenerated.
ndef raw_space(fd: long, counts: *long) -> long = "y_os_space";

/** Borrow a file to query the capacity, used bytes and bytes available to callers. */
def space(file: File) -> SpaceResult {
    if (file.fd < 0) { return io.error("space", io.CLOSED); };
    let counts: [long; 4] = [0; 4];
    let status = raw_space(file.fd, &counts[0]);
    if (status < 0) { return io.error("space", status); };
    space_from_blocks(counts[0], counts[1], counts[2], counts[3])
};
export { Space, SpaceInfo, SpaceResult, space, space_from_blocks };
