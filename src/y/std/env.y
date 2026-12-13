// Working directory and environment of this process.
import io;
import fs;

/** Get the current directory, without its trailing NUL. */
def cwd() -> io.TextResult {
    let buf: [byte; 4096] = [0; 4096];
    let n = os_call("y_os_getcwd", &buf[0], len(buf));
    if (n < 0) { return io.error("cwd", n); };
    if (n == 0) { return io.error("cwd", io.NO_PROGRESS); };
    let ok: io.Text = { value: from_bytes(buf[:n - 1]) };
    ok
};

/** Change the process-wide working directory. */
def chdir(dir: str) -> io.Error? {
    if (dir.contains("\x00")) { return some(io.error("chdir", io.INVALID).error); };
    let status = os_call("y_os_chdir", dir, len(dir));
    if (status < 0) { return some(io.error("chdir", status).error); };
    none
};

// Windows supplies a UTF-8 environment block; Linux exposes the initial
// environment via /proc. Scratch storage belongs to the caller, not a global.
def block() -> str? {
    if (os_call("y_os_environ", 0, 0) != -2) {
        return io.text_option(fs.read_text("/proc/self/environ"));
    };
    let buf: [byte; 98400] = [0; 98400];
    let n = os_call("y_os_environ", &buf[0], len(buf));
    if (n > 0) { some(from_bytes(buf[:n])) } else { none }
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

export { cwd, chdir, entries, get };
