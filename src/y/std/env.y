// Working directory and environment of this process.
import io;
import fs;

export { cwd, chdir, entries, get };

/** Get the current directory, without its trailing NUL. */
def cwd() -> Result<str, io.Error> {
    let buf: [byte; 4096] = [0; 4096];
    let n = os_call("y_os_getcwd", &buf[0], len(buf));
    if (n < 0) { return { error: io.error("cwd", n) }; };
    if (n == 0) { return { error: io.error("cwd", io.NO_PROGRESS) }; };
    { value: from_bytes(buf[:n - 1]) }
};

/** Change the process-wide working directory. */
def chdir(dir: str) -> io.Error? {
    if (dir.contains("\x00")) { return some(io.error("chdir", io.INVALID)); };
    let status = os_call("y_os_chdir", dir, len(dir));
    if (status < 0) { return some(io.error("chdir", status)); };
    none
};

// Windows supplies a UTF-8 environment block; Linux exposes the initial
// environment via /proc. Scratch storage belongs to the caller, not a global.
def try_environ(cap: long) -> str? {
    let dyn = io.buffer(cap);
    let m = os_call("y_os_environ", &dyn[0], cap);
    if (m > 0) { some(from_bytes(dyn[:m])) } else { none }
};

def block() -> str? {
    let buf: [byte; 98400] = [0; 98400];
    let n = os_call("y_os_environ", &buf[0], len(buf));
    if (n >= 0) { return if (n > 0) { some(from_bytes(buf[:n])) } else { none }; };
    if (n == -3 || n == -2) {
        match fs.read_text("/proc/self/environ") {
            { value: t } => { return some(t); },
            { error: _ } => {}
        };
        if let some(t) = try_environ(262144) { return some(t); };
        if let some(t) = try_environ(1048576) { return some(t); };
        if let some(t) = try_environ(4194304) { return some(t); };
        return try_environ(16777216);
    };
    match fs.read_text("/proc/self/environ") {
        { value: t } => some(t),
        { error: _ } => none
    }
};

/** Snapshot of the environment as NAME=value entries. */
def entries() -> [str] {
    let out: [str] = [];
    if let some(all) = block() {
        foreach (entry in split(all, chr(0))) {
            if (entry != "") { out += entry; };
        };
    };
    out
};

/** Value of name at process startup. An empty value differs from absence. */
def get(name: str) -> str? {
    if (len(name) == 0 || name.contains("=") || name.contains("\x00")) { return none; };
    let prefix = name + "=";
    if let some(all) = block() {
        foreach (entry in split(all, chr(0))) {
            if (entry.starts_with(prefix)) { return some(entry[len(prefix):]); };
        };
    };
    none
};
