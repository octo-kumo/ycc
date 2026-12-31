// test -- assertions, so no program writes its own.
//
// WHY THIS IS A std MODULE.  Programs that defined their own `ck` gave the
// same name four different meanings:
//
//   def ck(cond: bool, what: str) -> bool
//   def ck(got: long, want: long, what: str) -> bool
//   def ck(name: str, ok: bool, detail: str)
//   def ck(name: str, ok: bool, detail: str) -> void
//
// The second of those is not an assertion at all but an equality check wearing
// the name, so `ck(a, b, "name")` is an equality test there and a truthiness
// test everywhere else -- with no type error to stop it.  `ck_eq` had the same
// split over `-> long` versus `-> void`.  Five folders also each printed their
// own "N of M passed" line in a different format, which is why a reader cannot
// tell whether a green folder ran 41 assertions or 720.
//
// Legacy surface (kept for existing programs and their output contracts):
//
//   ck(name, ok, detail)     ck_eq(name, got, want)
//   ck_near(name, got, want, tol)    ck_str(name, got, want)
//   ck_bytes(name, got, want)
//   group(name)   checks()   failures()   report()
//
// EVERY assertion prints a DETAIL line on both outcomes, not just on failure.
// That is what audio/check.y does and it is why its failures were diagnosable
// without a rerun: a FAIL states what was measured and what was wanted.
//
// Output goes to STDOUT, like `print`.  Call `group()` to make a run readable.

import io;
import fs;
import json;
import env;

export { group, ck, ck_eq, ck_near, ck_str, ck_bytes,
    checks, failures, report,
    fail, skip,
    temp_dir, temp_file, temp_remove, with_temp_dir, with_temp_file,
    worker_init, worker_scope, worker_done, worker_check, worker_failure,
    worker_hit, worker_diff, current_scope };

let n_checks: long = 0;
let n_failed: long = 0;

// Worker runtime state (declared before fail/skip, which consult it).
let worker_fd: long = -1;
let worker_owned: bool = false;
let worker_depth: long = 0;
let worker_checks: long = 0;
let worker_kind: str = "";
let worker_reason: str = "";
let worker_scope_id: str = "";
let worker_hits: { str => bool } = {};
let worker_raise_count: long = 0;

// group(name) -- a labelled section.  A blank line first, so the sections read
// as sections rather than as one undifferentiated list of lines.
def group(name: str) -> void {
    println("");
    println(name);
};

// ck(name, ok, detail) -> bool -- the one assertion.
//
// Returns whether it PASSED, not whether it failed, so a caller can write
// `if (!ck(...)) { ... }` and mean what it says.  `detail` is printed on both
// outcomes: on a pass it is the measurement, on a fail it is the measurement
// beside the expectation.
def ck(name: str, ok: bool, detail: str) -> bool {
    n_checks = n_checks + 1;
    if (ok) {
        println("  ok    " + name);
        if (detail != "") { println("          " + detail); };
    } else {
        n_failed = n_failed + 1;
        println("  FAIL  " + name);
        println("          " + detail);
    };
    ok
};

// ck_eq(name, got, want) -> bool
def ck_eq(name: str, got: long, want: long) -> bool {
    ck(name, got == want, "got " + got as str + ", want " + want as str)
};

// ck_near(name, got, want, tol) -> bool -- for a quantity with a tolerance,
// which is almost every measured one: an RMS, a throughput, a pixel count.
def ck_near(name: str, got: long, want: long, tol: long) -> bool {
    let d = got - want;
    if (d < 0) { d = 0 - d };
    ck(name, d <= tol, "got " + got as str + ", want " + want as str
        + " +/- " + tol as str + " (off by " + d as str + ")")
};

// ck_str(name, got, want) -> bool
//
// The detail line is a SUMMARY on a pass and the whole value on a fail.  The
// first version printed both values always, which is fine for "abc" and
// useless for a pretty-printed JSON document: a passing comparison printed two
// identical forty-line blobs and buried the line under them.
def ck_str(name: str, got: str, want: str) -> bool {
    let same = got == want;
    if same {
        ck(name, true, got.length as str + " chars")
    } else {
        ck(name, false, "got " + got + ", want " + want)
    }
};

// ck_bytes(name, got, want) -> bool -- a `[byte]`, which `ck_eq` cannot take.
def ck_bytes(name: str, got: [byte], want: [byte]) -> bool {
    let same = got == want;
    let detail = got.length as str + " B, want " + want.length as str + " B";
    if (!same) {
        // The shared prefix, and then the first byte that differs -- but only
        // while BOTH arrays still have a byte there. Reporting the difference
        // is the whole point of this function, so it must not trap doing it:
        // the first version indexed got[i] and want[i] after the loop without
        // asking whether i was inside the shorter array, so ck_bytes("four
        // ones", four, three) died with "index out of bounds" instead of
        // reporting that one is a byte longer. Its own test found it.
        let i = 0;
        while (i < got.length && i < want.length && got[i] == want[i]) { i = i + 1 };
        if (i >= got.length) {
            detail = detail + "; want is " + (want.length - i) as str
            + " byte(s) longer";
        } else {
            if (i >= want.length) {
                detail = detail + "; got is " + (got.length - i) as str
                + " byte(s) longer";
            } else {
                detail = detail + "; first difference at byte " + i as str
                + ": got " + got[i] as str + ", want " + want[i] as str
            }
        }
    };
    ck(name, same, detail)
};

def checks() -> long { n_checks };
def failures() -> long { n_failed };

// report() -> long -- "N of M checks passed"; 0 if all passed, 1 otherwise.
// The return value is what a `check=` command exits on.
def report() -> long {
    println("");
    println((n_checks - n_failed) as str + " of " + n_checks as str
        + " checks passed");
    if (n_failed > 0) { 1 } else { 0 }
};

// ── Explicit failure and skip ───────────────────────────────────────────
//
// Inside a worker scope, fail() and skip() abort the current scope after its
// cleanup runs. Outside one (a plain program using std.test as a library),
// fail() reports and exits 1 and skip() reports and exits 0.

/** Fail the current test scope with message. Outside a scope, exit 1. */
def fail(message: str = "") -> void {
    let msg = if (message == "") { "test failed" } else { message };
    if (worker_depth > 0) {
        worker_failure(msg);
    } else {
        eprintln("FAIL  " + msg);
        exit(1);
    }
};

/** Skip the rest of the current test scope with reason. Outside a scope, exit 0. */
def skip(reason: str = "") -> void {
    if (worker_depth == 0) {
        println("skip  " + reason);
        exit(0);
    };
    if (worker_kind == "") {
        worker_kind = "skip";
        worker_reason = reason;
    };
    worker_raise();
};

// ── Temporary resources ─────────────────────────────────────────────────
//
// temp_dir/temp_file create unique paths under $TMPDIR (or /tmp). They return
// Result so a failed setup is reported like other fs operations; with_temp_dir
// and with_temp_file remove the resource on return or unwind and report setup
// failures through fail().

const TEMP_FALLBACK = "/tmp";
let temp_seq: long = 0;

def temp_root() -> str {
    if let some(d) = env.get("TMPDIR") {
        if d != "" { return d; };
    };
    if let some(d) = env.get("TEMP") {
        if d != "" { return d; };
    };
    TEMP_FALLBACK
};

def temp_name(prefix: str) -> str {
    temp_seq += 1;
    let p = if (prefix == "") { "ytest-" } else { prefix };
    let root = temp_root();
    let slash = if (root.ends_with("/")) { "" } else { "/" };
    root + slash + p + clock_us() as str + "-" + temp_seq as str
};

/** Create a fresh temporary directory and return its path. */
def temp_dir(prefix: str = "ytest-") -> Result<str, io.Error> {
    let attempt = 0;
    while (attempt < 100) {
        let path = temp_name(prefix);
        let made = fs.make_dir(path);
        if (made is Ok<void>) { return { value: path }; };
        let code = (made as Err<io.Error>).error.code;
        if (code != -17) { return made; };
        attempt += 1;
    };
    { error: io.error("temp_dir", -17) }
};

/** Create a fresh temporary file holding content and return its path. */
def temp_file(prefix: str = "ytest-", content: str = "") -> Result<str, io.Error> {
    let attempt = 0;
    while (attempt < 100) {
        let path = temp_name(prefix);
        let opened = fs.create_new(path);
        if (opened is Err<io.Error>) {
            let code = (opened as Err<io.Error>).error.code;
            if (code == -17) { attempt += 1; continue; };
            return opened;
        };
        let file = (opened as Ok<fs.File>).value;
        let wrote = file.write_all(content.bytes());
        let closed = file.close();
        if (wrote is Err<io.Error>) {
            let _ = fs.remove_file(path);
            return wrote;
        };
        if (closed is Err<io.Error>) {
            let _ = fs.remove_file(path);
            return closed;
        };
        return { value: path };
    };
    { error: io.error("temp_file", -17) }
};

/** Remove a file or directory tree; ignore paths that are already gone. */
def temp_remove(path: str) -> void {
    if (path == "") { return; };
    let _ = fs.remove_all(path);
};

/** Run body with a fresh temporary directory; remove it afterward, even on failure. */
def with_temp_dir(body: (str) -> void, prefix: str = "ytest-") -> void {
    match temp_dir(prefix) {
        { value: path } => {
            defer temp_remove(path);
            body(path);
        },
        { error: e } => {
            fail("temp_dir: " + e.operation + " (" + e.code as str + ")");
        }
    };
};

/** Run body with a fresh temporary file; remove it afterward, even on failure. */
def with_temp_file(body: (str) -> void, prefix: str = "ytest-", content: str = "") -> void {
    match temp_file(prefix, content) {
        { value: path } => {
            defer temp_remove(path);
            body(path);
        },
        { error: e } => {
            fail("temp_file: " + e.operation + " (" + e.code as str + ")");
        }
    };
};

// ── Worker event runtime ────────────────────────────────────────────────
//
// A test worker writes newline records to the file named by worker_init:
//   S<TAB>id                       scope start
//   E<TAB>id<TAB>status<TAB>assertions<TAB>duration_ms
//   F<TAB>id<TAB>"message"         failure (JSON-quoted)
//   K<TAB>id<TAB>"reason"          skip (JSON-quoted)
//   C<TAB>site                     coverage hit
//   D                              worker done
//
// worker_scope calls body once, catches a worker_raise from fail/skip via the
// compiler's test-mode unwind, and records this scope's direct assertion count.
// Nested scopes restore the parent's counters so each scope reports its own.

// Called after a failure or skip is recorded. Native test-mode code sets the
// pending flag when this function returns and unwinds to worker_scope.
def worker_raise() -> void { worker_raise_count += 1; };

def worker_quote(s: str) -> str { "\"" + json.escape(s) + "\"" };

def worker_write(record: str) -> void {
    if (worker_fd < 0) { return; };
    let file = fs.from_fd(worker_fd);
    let data = record.bytes();
    let off = 0;
    while (off < len(data)) {
        let n = file.write_from(data, off, len(data) - off);
        if (n <= 0) { return; };
        off += n;
    };
};

def worker_close_file() -> void {
    if (worker_owned && worker_fd >= 0) {
        let file = fs.from_fd(worker_fd);
        let _ = file.close();
    };
    worker_fd = -1;
    worker_owned = false;
};

/** Open the worker event file ("-" means stderr, "" discards events). */
def worker_init(events: str) -> void {
    worker_close_file();
    worker_depth = 0;
    worker_checks = 0;
    worker_kind = "";
    worker_reason = "";
    worker_scope_id = "";
    worker_hits = {};
    worker_raise_count = 0;
    if (events == "") { return; };
    if (events == "-") { worker_fd = 2; return; };
    match fs.open(events, "a") {
        { value: file } => {
            worker_fd = file.fd;
            worker_owned = true;
        },
        { error: e } => {
            eprintln("worker_init: " + events + ": " + e.operation + " " + e.code as str);
            exit(1);
        }
    };
};

/** Count one direct assertion in the current scope. */
def worker_check() -> void { worker_checks += 1; };

/** Id of the innermost worker_scope, or "" outside any scope. */
def current_scope() -> str { worker_scope_id };

/** Record a failure and raise through worker_raise(); aborts the current scope. */
def worker_failure(message: str) -> void {
    let msg = if (message == "") { "assertion failed" } else { message };
    if (worker_kind == "") {
        worker_kind = "fail";
        worker_reason = msg;
    } else if (worker_kind == "skip") {
        worker_kind = "fail";
        worker_reason = "cleanup failed: " + msg + " (after skip: " + worker_reason + ")";
    } else {
        // A failure raised during cleanup keeps the original failure too.
        worker_reason = worker_reason + "\n" + msg;
    };
    worker_raise();
};

/** Record a coverage hit for site. Repeated hits in one worker are merged. */
def worker_hit(site: str) -> void {
    if site in worker_hits { return; };
    worker_hits[site] = true;
    worker_write("C\t" + site + "\n");
};

/** Run body as the named scope and emit its start/end records. */
def worker_scope(id: str, body: () -> void) -> void {
    let saved_checks = worker_checks;
    let saved_kind = worker_kind;
    let saved_reason = worker_reason;
    let saved_scope = worker_scope_id;
    worker_checks = 0;
    worker_kind = "";
    worker_reason = "";
    worker_scope_id = id;
    worker_depth += 1;
    worker_write("S\t" + id + "\n");
    let started = clock_us();
    body();
    worker_scope_id = saved_scope;
    let elapsed = (clock_us() - started) / 1000;
    worker_depth -= 1;
    let kind = worker_kind;
    let reason = worker_reason;
    worker_kind = "";
    worker_reason = "";
    if (kind == "fail") { worker_write("F\t" + id + "\t" + worker_quote(reason) + "\n"); };
    if (kind == "skip") { worker_write("K\t" + id + "\t" + worker_quote(reason) + "\n"); };
    let status = if (kind == "fail") { "fail" } else if (kind == "skip") { "skip" } else { "pass" };
    worker_write("E\t" + id + "\t" + status + "\t" + worker_checks as str
        + "\t" + elapsed as str + "\n");
    worker_checks = saved_checks;
    worker_kind = saved_kind;
    worker_reason = saved_reason;
};

/** Emit the done record and close the event file. */
def worker_done() -> void {
    worker_write("D\n");
    worker_close_file();
};

// ── Assertion value diff ────────────────────────────────────────────────

const DIFF_LIMIT = 200;

type DiffLine = { no: long, text: str, col: long };

def diff_at(got: str, want: str) -> long {
    let n = if (len(got) < len(want)) { len(got) } else { len(want) };
    let i = 0;
    while (i < n && byte_at(got, i) == byte_at(want, i)) { i += 1; };
    i
};

def diff_line(s: str, at: long) -> DiffLine {
    let stop = if (at < len(s)) { at } else { len(s) };
    let no = 1;
    let start = 0;
    let i = 0;
    while (i < stop) {
        if (byte_at(s, i) == 10) {
            no += 1;
            start = i + 1;
        };
        i += 1;
    };
    let end = start;
    while (end < len(s) && byte_at(s, end) != 10) { end += 1; };
    { no: no, text: s[start:end], col: stop - start }
};

def diff_clip(s: str, at: long) -> str {
    if (len(s) <= DIFF_LIMIT) { return s; };
    let start = if (at > 40) { at - 40 } else { 0 };
    if (start > len(s)) { start = len(s); };
    let stop = if (start + DIFF_LIMIT < len(s)) { start + DIFF_LIMIT } else { len(s) };
    let pre = if (start > 0) { "..." } else { "" };
    let post = if (stop < len(s)) { "..." } else { "" };
    pre + s[start:stop] + post
};

/** Bounded failure detail: first differing line or byte, and got/expected. */
def worker_diff(got: str, want: str) -> str {
    let at = diff_at(got, want);
    if (got == want) {
        return "\n  got " + diff_clip(got, 0) + ", expected " + diff_clip(want, 0);
    };
    let multi = got.contains("\n") || want.contains("\n");
    if (multi) {
        let gl = diff_line(got, at);
        let wl = diff_line(want, at);
        let g = diff_clip(gl.text, gl.col);
        let w = diff_clip(wl.text, wl.col);
        let note = if (gl.no == wl.no) {
            "\n  first differs on line " + gl.no as str
        } else {
            "\n  first differs on line " + gl.no as str + " vs " + wl.no as str
        };
        return "\n  got " + g + ", expected " + w + note;
    };
    let g = diff_clip(got, at);
    let w = diff_clip(want, at);
    let clipped = len(got) > DIFF_LIMIT || len(want) > DIFF_LIMIT;
    if (clipped || at > 20) {
        return "\n  got " + g + ", expected " + w
        + "\n  first differs at byte " + at as str;
    };
    "\n  got " + g + ", expected " + w
};
