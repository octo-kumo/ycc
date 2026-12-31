// ycc test — discover, compile and run test scopes in isolated workers.
//
// The runner does not link or interpret test programs itself: a worker is a
// fresh compilation with --test-worker, followed by one process run. Events are
// read from a separate file so program stdout/stderr cannot corrupt them.
import fs;
import env;
import json;
import process;
import io;
import hostos from "./host_linux.y";
import scopes from "./test_scopes.y";
import cov from "./test_coverage.y";
import progress from "./test_progress.y";
import cfg from "./config.y";

export { test_run };

const TR_DEFAULT_TIMEOUT = 60;
const TR_OUTPUT_LIMIT = 65536;

type TRResult = {
    id: str,
    parent: str,
    line: long,
    col: long,
    group: bool,
    ended: bool,
    status: str,
    assertions: long,
    duration: long,
    failures: [str],
    reason: str
};

type TRPlan = { file: str, implicit: bool, scopes: [TRResult] };

type TRFile = {
    file: str,
    scopes: [TRResult],
    event_path: str,
    out: str,
    err: str,
    error: str,
    timed_out: bool,
    done: bool
};

type TRError = { file: str, message: str };
type TRParse = { error: str, done: bool };

let tr_cwd = "";
let tr_scratch_seq = 0;

def tr_shell_arg_safe(s: str) -> bool {
    if !hostos.is_windows() { return true; };
    !(s.contains("%") || s.contains("\"") || s.contains("\n") || s.contains("\r"))
};

def tr_usage() -> void {
    print("usage: ycc test [OPTIONS] [FILE|DIR...]\n");
    print("\n");
    print("  --filter TEXT     run scopes whose full id contains TEXT\n");
    print("  --list            list selected cases without compiling or running\n");
    print("  --coverage        report executable project coverage\n");
    print("  --json            print one machine-readable JSON report\n");
    print("  --progress MODE   terminal display: summary (default), rolling or simple (output.test_progress)\n");
    print("  --color=MODE      auto, always or never (respects NO_COLOR)\n");
    print("  --timeout N       per-worker timeout in seconds (default " + TR_DEFAULT_TIMEOUT as str + ")\n")
};

def tr_q(s: str) -> str {
    if hostos.is_windows() { return "\"" + s.replace("\"", "\\\"") + "\""; };
    "'" + s.replace("'", "'\\''") + "'"
};

def tr_read(path: str) -> str {
    if let { value: text } = fs.read_text(path) { return text; };
    ""
};

def tr_clip(s: str, limit: long) -> str {
    if len(s) <= limit { return s; };
    s[:limit] + "\n... (truncated)"
};

def tr_to_long(s: str) -> long {
    let v = s to long;
    if v == none { return 0; };
    v!
};

def tr_cwd_now() -> str {
    if let { value: d } = env.cwd() { return d; };
    "."
};

def tr_norm(p: str) -> str {
    let s = p.replace("\\", "/");
    while s.starts_with("./") { s = s[2:]; };
    if tr_cwd != "" {
        let pref = if tr_cwd.ends_with("/") { tr_cwd } else { tr_cwd + "/" };
        if s == tr_cwd { return "."; };
        if s.starts_with(pref) { s = s[len(pref):]; };
    };
    while s.starts_with("./") { s = s[2:]; };
    if s == "" { return "."; };
    s
};

def tr_has_test_segment(p: str) -> bool {
    let q = "/" + p.replace("\\", "/");
    q.contains("/test/") || q.ends_with("/test")
};

def tr_is_implicit(p: str) -> bool {
    if tr_has_test_segment(p) { return true; };
    !p.starts_with("/") && tr_has_test_segment(tr_cwd)
};

def tr_reserved(p: str) -> bool {
    let q = "/" + p.replace("\\", "/");
    q.contains("/test/support/") || q.contains("/test/fixtures/")
};

def tr_add_unique(xs: [str], p: str) -> void {
    for x in xs {
        if x == p { return; };
    };
    xs += p;
};

def tr_sort(xs: [str]) -> [str] {
    xs.sorted((a, b) => a < b ? -1 : a > b ? 1 : 0)
};

def tr_sep(dir: str, name: str) -> str {
    if dir == "" { return name; };
    if dir.ends_with("/") { return dir + name; };
    dir + "/" + name
};

def tr_skip_dir(dir: str, name: str) -> bool {
    if name.starts_with(".") || name in ["node_modules", "vendor", "build", "_check", "dist"] { return true; };
    let np = tr_norm(tr_sep(dir, name));
    let q = "/" + np + "/";
    if q.contains("/test/support/") || q.contains("/test/fixtures/") { return true; };
    false
};

def tr_collect_dir(dir: str, out: [str]) -> void {
    if fs.exists(tr_sep(dir, ".ycc-test-ignore")) { return; };
    let names: [str] = [];
    if let { value: xs } = fs.list_dir(dir) { names = xs; };
    for name in names {
        let p = tr_sep(dir, name);
        if fs.is_dir(p, false) {
            if !tr_skip_dir(dir, name) { tr_collect_dir(p, out); };
        } else if name.ends_with(".y") {
            let np = tr_norm(p);
            if !tr_reserved(np) { tr_add_unique(out, np); };
        };
    };
};

def tr_make_scratch() -> str {
    let base = env.get("TMPDIR") ?? "";
    if base == "" { base = env.get("TEMP") ?? ""; };
    if base == "" { base = env.get("TMP") ?? ""; };
    if base == "" { base = "/tmp"; };
    base = base.replace("\\", "/");
    if !base.starts_with("/") {
        let drive = len(base) >= 2 && base[1] == ':';
        if !drive { base = tr_cwd + "/" + base; };
    };
    let tries = 0;
    while tries < 100 {
        tr_scratch_seq += 1;
        let p = base + "/ycc-test." + clock_us() as str + "." + tr_scratch_seq as str;
        if !(fs.make_dir(p, 0o700) is Err<io.Error>) { return p; };
        tries += 1;
    };
    ""
};

def tr_remove(path: str) -> void {
    if path != "" && fs.exists(path) { fs.remove_file(path); };
};

def tr_cleanup(scratch: str, temps: [str]) -> void {
    for p in temps { tr_remove(p); };
    if scratch != "" && fs.exists(scratch) { fs.remove_dir(scratch); };
};

// Run a shell command with an optional GNU timeout wrapper. A timeout exits
// with 124; callers distinguish it from an ordinary nonzero program status.
def tr_shell_status(script: str, timeout: long, p: Progress, events: str) -> long {
    let cmd = script;
    if timeout > 0 && !hostos.is_windows() {
        cmd = "timeout -k 1 " + timeout as str + "s " + script;
    };
    // Poll a separate waiter so fast workers finish without waiting for a tick.
    if p.mode != "summary" && !hostos.is_windows() {
        let pid = syscall(hostos.nr(57), 17, 0, 0, 0, 0);
        if pid == 0 { exit(tr_run_shell(cmd)); }
        if pid < 0 { return tr_run_shell(cmd); }
        let pidfd = syscall(434, pid, 0); // pidfd_open on x64 and arm64
        if pidfd >= 0 {
            let event: [long; 1] = [pidfd | (1 << 32)];
            while true {
                let delay: [long; 2] = [0, 80000000];
                let ready = syscall(hostos.nr(271), &event[0], 1, &delay[0], 0, 0);
                if ready == -4 { continue; }
                if ready != 0 { break; }
                let before = p.offset;
                if events != "" { progress.observe(p, events); }
                if p.mode == "simple" || p.offset != before { progress.draw(p); }
            }
            syscall(hostos.nr(3), pidfd);
        }
        return wait_pid(pid);
    }
    tr_run_shell(cmd)
}

def tr_run_shell(cmd: str) -> long {
    match process.run(process.shell(cmd)) {
        { value: st } => st.code,
        { error: _ } => -1
    }
};

def tr_unquote(raw: str) -> str {
    match json.parse(raw) {
        { value: v } => {
            if let { s: message } = v { return message; };
            return raw;
        },
        { error: _ } => { return raw; }
    };
    raw
};

def tr_any_failed(rs: [TRResult]) -> bool {
    for sc in rs {
        if sc.status == "fail" { return true; };
    };
    false
};

def tr_find_result(rs: [TRResult], id: str) -> long {
    for i in 0..len(rs) {
        if rs[i].id == id { return i; };
    };
    -1
};

def tr_parse_events(text: str, rs: [TRResult]) -> TRParse {
    let parsed: TRParse = { error: "", done: false };
    for raw in split(text, "\n") {
        let line = if raw.ends_with("\r") { raw[:len(raw) - 1] } else { raw };
        if line == "" { continue; };
        if line == "D" { parsed.done = true; continue; };
        let f = split(line, "\t");
        let kind = f[0];
        if kind == "S" {
            if len(f) < 2 {
                if parsed.error == "" { parsed.error = "missing scope id in S event"; };
            } else if tr_find_result(rs, f[1]) < 0 {
                if parsed.error == "" { parsed.error = "event for unknown scope '" + f[1] + "'"; };
            };
        } else if kind == "E" {
            if len(f) < 5 {
                if parsed.error == "" { parsed.error = "short E event"; };
            } else {
                let at = tr_find_result(rs, f[1]);
                if at < 0 {
                    if parsed.error == "" { parsed.error = "event for unknown scope '" + f[1] + "'"; };
                } else {
                    let status = f[2];
                    if !(status in ["pass", "fail", "skip"]) {
                        if parsed.error == "" { parsed.error = "unknown scope status '" + status + "'"; };
                    } else {
                        rs[at].ended = true;
                        rs[at].status = status;
                        rs[at].assertions = tr_to_long(f[3]);
                        rs[at].duration = tr_to_long(f[4]);
                    };
                };
            };
        } else if kind == "F" {
            if len(f) < 3 {
                if parsed.error == "" { parsed.error = "short F event"; };
            } else {
                let at = tr_find_result(rs, f[1]);
                if at >= 0 { rs[at].failures += tr_unquote(f[2]); }
                else if parsed.error == "" { parsed.error = "event for unknown scope '" + f[1] + "'"; };
            };
        } else if kind == "K" {
            if len(f) < 3 {
                if parsed.error == "" { parsed.error = "short K event"; };
            } else {
                let at = tr_find_result(rs, f[1]);
                if at >= 0 { rs[at].reason = tr_unquote(f[2]); }
                else if parsed.error == "" { parsed.error = "event for unknown scope '" + f[1] + "'"; };
            };
        } else if kind == "C" {
            // Coverage hits are consumed from the event file by test_coverage.
        } else {
            if parsed.error == "" { parsed.error = "unknown event '" + tr_clip(kind, 40) + "'"; };
        };
    };
    parsed
};

def tr_finalize(f: TRFile) -> void {
    let rs = f.scopes;
    for i in 0..len(rs) {
        if rs[i].ended { continue; };
        rs[i].status = "blocked";
        let why = rs[i].reason;
        if rs[i].parent != "" {
            let pi = tr_find_result(rs, rs[i].parent);
            if pi >= 0 {
                if rs[pi].status == "skip" {
                    rs[i].status = "skip";
                    if why == "" { why = rs[pi].reason; };
                } else if rs[pi].status == "fail" {
                    rs[i].status = "blocked";
                    if why == "" { why = "blocked by " + rs[pi].id; };
                } else if rs[pi].status == "blocked" {
                    rs[i].status = "blocked";
                    if why == "" { why = rs[pi].reason; };
                };
            };
        };
        if rs[i].status == "blocked" && why == "" {
            if f.error != "" { why = "worker did not complete"; }
            else { why = "not run"; };
        };
        if rs[i].status == "skip" && why == "" { why = "skipped"; };
        rs[i].reason = why;
    };
};

def tr_run_file(plan: TRPlan, index: long, scratch: str, compiler: str,
        filter: str, timeout: long, cov_inv: str, temps: [str], p: Progress) -> TRFile {
    let stem = scratch + "/t" + index as str;
    let ext = if hostos.is_windows() { ".exe" } else { ".bin" };
    let event_path = stem + ".events";
    let bin_path = stem + ext;
    let cout = stem + ".cout";
    let cerr = stem + ".cerr";
    let rout = stem + ".rout";
    let rerr = stem + ".rerr";
    temps += event_path; temps += bin_path; temps += cout; temps += cerr;
    temps += rout; temps += rerr;
    tr_remove(event_path);
    tr_remove(bin_path);
    tr_remove(cout); tr_remove(cerr); tr_remove(rout); tr_remove(rerr);

    let f: TRFile = {
        file: plan.file,
        scopes: plan.scopes,
        event_path: event_path,
        out: "",
        err: "",
        error: "",
        timed_out: false,
        done: false
    };

    let file_arg = if plan.file.starts_with("-") { "./" + plan.file } else { plan.file };
    let cmd = tr_q(compiler) + " " + tr_q("--test-worker=" + event_path)
        + " " + tr_q("--test-filter=" + filter);
    if plan.implicit { cmd += " --test-implicit"; };
    if cov_inv != "" { cmd += " " + tr_q("--test-coverage=" + cov_inv); };
    cmd += " --no-cache " + tr_q(file_arg) + " -o " + tr_q(bin_path);
    let ccmd = cmd + " > " + tr_q(cout) + " 2> " + tr_q(cerr);
    let cstatus = tr_shell_status(ccmd, timeout, p, "");
    if cstatus != 0 {
        f.out = tr_read(cout);
        f.err = tr_read(cerr);
        if cstatus == 124 {
            f.error = "compile timed out after " + timeout as str + "s";
            f.timed_out = true;
        } else {
            f.error = "compile failed (exit " + cstatus as str + ")";
        };
        tr_finalize(f);
        return f;
    };

    tr_remove(event_path);
    let stdin_redir = if hostos.is_windows() { " < NUL" } else { " < /dev/null" };
    // A compiler can need much more address space than its output. Apply
    // the optional Linux limit only to the test, inside the timeout.
    let run = tr_q(bin_path);
    if hostos.name() == "linux" {
        let kb = tr_to_long(env.get("YTEST_WORKER_MEM_KB") ?? "");
        if kb > 0 { run = "sh -c " + tr_q("ulimit -v " + kb as str + " && exec " + run) }
    }
    let rcmd = run + " > " + tr_q(rout) + " 2> " + tr_q(rerr) + stdin_redir;
    let rstatus = tr_shell_status(rcmd, timeout, p, event_path);
    f.out = tr_read(rout);
    f.err = tr_read(rerr);
    let parsed = tr_parse_events(tr_read(event_path), f.scopes);
    f.done = parsed.done;
    if rstatus == 124 {
        f.timed_out = true;
        f.error = "worker timed out after " + timeout as str + "s";
    } else if !parsed.done {
        if rstatus > 128 {
            f.error = "worker terminated by signal " + (rstatus - 128) as str + " without completing";
        } else if rstatus < 0 {
            f.error = "worker failed to start";
        } else if rstatus == 0 {
            f.error = "worker exited without completing";
        } else {
            f.error = "worker exited with code " + rstatus as str + " without completing";
        };
    } else if parsed.error != "" {
        f.error = "invalid worker events: " + parsed.error;
    } else if rstatus != 0 && !tr_any_failed(f.scopes) {
        f.error = "worker exited with code " + rstatus as str + " after completing";
    };
    tr_finalize(f);
    f
};

def tr_print_indented(text: str, prefix: str) -> void {
    let t = text;
    while t.ends_with("\n") || t.ends_with("\r") { t = t[:len(t) - 1]; };
    if t == "" { return; };
    for line in split(t, "\n") {
        let clean = if line.ends_with("\r") { line[:len(line) - 1] } else { line };
        println(prefix + clean);
    };
};

def tr_jstr(s: str) -> str {
    "\"" + json.escape(s) + "\""
};

def tr_count(n: long, one: str, many: str) -> str {
    if n == 1 { "1 " + one } else { n as str + " " + many }
};

def tr_covered_total(files: [TRFile]) -> TRCounts {
    let c: TRCounts = { passed: 0, failed: 0, skipped: 0, blocked: 0, assertions: 0, active: 0 };
    for f in files {
        if len(f.scopes) > 0 { c.active += 1; };
        for sc in f.scopes {
            c.assertions += sc.assertions;
            if sc.status == "pass" && !sc.group { c.passed += 1; };
            if sc.status == "fail" && !sc.group { c.failed += 1; };
            if sc.status == "skip" && !sc.group { c.skipped += 1; };
            if sc.status == "blocked" && !sc.group { c.blocked += 1; };
        };
    };
    c
};

type TRCounts = {
    passed: long,
    failed: long,
    skipped: long,
    blocked: long,
    assertions: long,
    active: long
};

def tr_ok(files: [TRFile], errors: [TRError], c: TRCounts) -> bool {
    if len(errors) > 0 { return false; };
    if c.blocked > 0 { return false; };
    for f in files {
        if f.error != "" { return false; };
        for sc in f.scopes {
            if sc.status == "fail" { return false; };
        };
    };
    true
};

def tr_terminal(files: [TRFile], errors: [TRError], c: TRCounts, duration_ms: long,
        cov_text: str, p: Progress, ok: bool) -> void {
    let indent = p.pretty ? "      " : "  ";
    let error = progress.paint(p.error_color, "ERROR", "ERROR") + " ";
    for e in errors {
        eprintln(error + e.file);
        tr_print_indented(e.message, indent);
    };
    for f in files {
        let had_failure = false;
        if f.error != "" {
            eprintln(error + f.file);
            tr_print_indented(f.error, indent);
            if trim(f.err) != "" { tr_print_indented(tr_clip(f.err, TR_OUTPUT_LIMIT), indent); };
            if trim(f.out) != "" { tr_print_indented(tr_clip(f.out, TR_OUTPUT_LIMIT), indent); };
        };
        for sc in f.scopes {
            if sc.status == "fail" {
                had_failure = true;
                println(progress.paint(p.color, "FAIL", "FAIL"), "  ", sc.id);
                if len(sc.failures) == 0 { println(indent, "test failed"); }
                else {
                    for msg in sc.failures { tr_print_indented(tr_clip(msg, TR_OUTPUT_LIMIT), indent); };
                };
            } else if !sc.group && (sc.status == "skip" || sc.status == "blocked") {
                let blocked = sc.status == "blocked";
                if blocked { had_failure = true; }
                let label = blocked ? "BLOCK" : "SKIP";
                println(progress.paint(p.color, label, label), blocked ? " " : "  ", sc.id);
                if sc.reason != "" { tr_print_indented(tr_clip(sc.reason, TR_OUTPUT_LIMIT), indent); };
            };
        };
        if f.error == "" && had_failure {
            if trim(f.out) != "" {
                println(indent, progress.paint(p.color, "dim", "output:"));
                tr_print_indented(tr_clip(f.out, TR_OUTPUT_LIMIT), indent + "  ");
            };
            if trim(f.err) != "" {
                println(indent, progress.paint(p.color, "dim", "stderr:"));
                tr_print_indented(tr_clip(f.err, TR_OUTPUT_LIMIT), indent + "  ");
            };
        };
    };
    let parts: [str] = [];
    let active = tr_count(c.active, "file", "files");
    let checks = tr_count(c.assertions, "assertion", "assertions");
    let elapsed = duration_ms as str + " ms";
    if !p.pretty { parts += active }
    parts += progress.paint(p.color && c.passed > 0, "PASS", c.passed as str + " passed");
    if c.failed || !p.pretty { parts += progress.paint(p.color, "FAIL", c.failed as str + " failed") }
    if c.skipped || !p.pretty { parts += progress.paint(p.color, "SKIP", c.skipped as str + " skipped") }
    if c.blocked { parts += progress.paint(p.color, "BLOCK", c.blocked as str + " blocked") }
    if p.pretty {
        if !ok || c.skipped { println() }
        let label = ok ? "PASS" : "FAIL";
        println(progress.paint(p.color, label, label), "  ", join(parts, " · "));
        println(indent, progress.paint(p.color, "dim", join([active, checks, elapsed], " · ")));
    } else {
        parts += checks;
        parts += elapsed;
        println(join(parts, " · "));
    }
    if cov_text != "" {
        if !cov_text.ends_with("\n") { println(cov_text); } else { print(cov_text); };
    };
};

def tr_file_errors(files: [TRFile], errors: [TRError]) -> [TRError] {
    let all: [TRError] = [];
    for e in errors { all += e; };
    for f in files {
        if f.error != "" {
            let msg = f.error;
            if trim(f.err) != "" { msg += "\n" + tr_clip(f.err, TR_OUTPUT_LIMIT); };
            if trim(f.out) != "" { msg += "\n" + tr_clip(f.out, TR_OUTPUT_LIMIT); };
            all += { file: f.file, message: msg };
        };
    };
    all
};

def tr_json(files: [TRFile], errors: [TRError], c: TRCounts, duration_ms: long,
        ok: bool, cov_json: str) -> void {
    let tests: [str] = [];
    for f in files {
        for sc in f.scopes {
            let fails: [str] = [];
            for msg in sc.failures { fails += tr_jstr(msg); };
            tests += "{\"id\":" + tr_jstr(sc.id)
                + ",\"file\":" + tr_jstr(f.file)
                + ",\"line\":" + sc.line as str
                + ",\"col\":" + sc.col as str
                + ",\"group\":" + (if sc.group { "true" } else { "false" })
                + ",\"status\":" + tr_jstr(sc.status)
                + ",\"assertions\":" + sc.assertions as str
                + ",\"duration_ms\":" + sc.duration as str
                + ",\"failures\":[" + join(fails, ",") + "]"
                + ",\"reason\":" + tr_jstr(sc.reason) + "}";
        };
    };
    let all_err = tr_file_errors(files, errors);
    let err_parts: [str] = [];
    for e in all_err {
        err_parts += "{\"file\":" + tr_jstr(e.file) + ",\"message\":" + tr_jstr(tr_clip(e.message, TR_OUTPUT_LIMIT)) + "}";
    };
    let out = "{\"ok\":" + (if ok { "true" } else { "false" })
        + ",\"files\":" + c.active as str
        + ",\"passed\":" + c.passed as str
        + ",\"failed\":" + c.failed as str
        + ",\"skipped\":" + c.skipped as str
        + ",\"blocked\":" + c.blocked as str
        + ",\"assertions\":" + c.assertions as str
        + ",\"duration_ms\":" + duration_ms as str
        + ",\"tests\":[" + join(tests, ",") + "]"
        + ",\"errors\":[" + join(err_parts, ",") + "]";
    if cov_json != "" { out += ",\"coverage\":" + cov_json; };
    out += "}";
    println(out);
};

def tr_list(plans: [TRPlan], errors: [TRError], json_flag: bool) -> void {
    if len(errors) > 0 {
        for e in errors {
            eprintln("ERROR " + e.file);
            tr_print_indented(e.message, "  ");
        };
        exit(1);
    };
    let ids: [str] = [];
    for plan in plans {
        for sc in plan.scopes {
            if !sc.group { ids += sc.id; };
        };
    };
    if json_flag {
        let parts: [str] = [];
        for id in ids { parts += tr_jstr(id); };
        println("[" + join(parts, ",") + "]");
    } else {
        for id in ids { println(id); };
    };
};

def test_run(args: [str], compiler: str) -> void {
    let t0 = clock_us();
    tr_cwd = tr_cwd_now().replace("\\", "/");
    let paths: [str] = [];
    let filter = "";
    let cov_flag = false;
    let json_flag = false;
    let list_flag = false;
    let mode = "";
    let colors = "";
    let timeout = TR_DEFAULT_TIMEOUT;
    let want_help = false;
    let arg_error = "";
    let i = 0;
    while i < len(args) {
        let a = args[i];
        i += 1;
        if a == "--" {
            while i < len(args) { paths += args[i]; i += 1; };
            break;
        } else if a == "--help" || a == "-h" {
            want_help = true;
        } else if a == "--json" {
            json_flag = true;
        } else if a == "--list" {
            list_flag = true;
        } else if a == "--coverage" {
            cov_flag = true;
        } else if a.starts_with("--color=") {
            colors = a[8:];
            if !(colors in ["auto", "always", "never"]) { arg_error = "--color wants auto, always or never"; }
        } else if a == "--progress" || a.starts_with("--progress=") {
            if a != "--progress" { mode = a[11:]; }
            else if i < len(args) { mode = args[i]; i++; }
            else { arg_error = "--progress needs a value"; break; }
            let choices = cfg.option("output.test_progress").choices;
            if !(mode in choices) { arg_error = "--progress wants " + join(choices, ", "); }
        } else if a.starts_with("--filter=") {
            filter = a[9:];
        } else if a == "--filter" {
            if i < len(args) { filter = args[i]; i += 1; }
            else { arg_error = "--filter needs a value"; };
        } else if a.starts_with("--timeout=") {
            let n = a[10:] to long;
            if n == none || n! <= 0 { arg_error = "--timeout wants a positive number"; }
            else { timeout = n!; };
        } else if a == "--timeout" {
            if i < len(args) {
                let n = args[i] to long;
                i += 1;
                if n == none || n! <= 0 { arg_error = "--timeout wants a positive number"; }
                else { timeout = n!; };
            } else { arg_error = "--timeout needs a value"; };
        } else if a.starts_with("-") {
            arg_error = "unknown option '" + a + "'";
        } else {
            paths += a;
        };
    };
    if arg_error != "" {
        eprintln("ycc test: ", arg_error);
        exit(1);
    };
    if want_help { tr_usage(); return; };
    if !tr_shell_arg_safe(compiler) || !tr_shell_arg_safe(filter) {
        eprintln("ycc test: path contains characters unsafe for the shell");
        exit(1);
    };

    let errors: [TRError] = [];
    let raw: [str] = [];
    if len(paths) == 0 {
        tr_collect_dir(".", raw);
    } else {
        for p in paths {
            let np = tr_norm(p);
            if !tr_shell_arg_safe(np) {
                errors += { file: np, message: "path contains characters unsafe for the shell" };
            } else if fs.is_file(np) {
                tr_add_unique(raw, np);
            } else if fs.is_dir(np) {
                tr_collect_dir(np, raw);
            } else {
                errors += { file: np, message: "no such file or directory" };
            };
        };
    };

    let plans: [TRPlan] = [];
    let candidates = 0;
    for file in tr_sort(raw) {
        // Directory entries need the same checks as explicit arguments.
        // Tabs and line endings are delimiters in the worker event stream.
        if !tr_shell_arg_safe(file) || file.contains("\t") || file.contains("\n") || file.contains("\r") {
            errors += { file, message: "unsupported characters in test path" };
            continue;
        };
        let src = "";
        let read_ok = false;
        if let { value: text } = fs.read_text(file) { src = text; read_ok = true; };
        if !read_ok {
            errors += { file: file, message: "cannot read file" };
            continue;
        };
        let implicit = tr_is_implicit(file);
        let found = scopes.test_scan(src, file, implicit, filter);
        if scopes.scan_error != "" {
            errors += { file: file, message: scopes.scan_error };
            continue;
        };
        if len(found) == 0 { continue; };
        candidates += 1;
        let rs: [TRResult] = [];
        let selected_any = false;
        for sc in found {
            if !sc.selected { continue; };
            selected_any = true;
            rs += {
                id: sc.id,
                parent: sc.parent,
                line: sc.line,
                col: sc.col,
                group: sc.group,
                ended: false,
                status: "",
                assertions: 0,
                duration: 0,
                failures: [],
                reason: ""
            };
        };
        if selected_any { plans += { file: file, implicit: implicit, scopes: rs }; };
    };

    if list_flag {
        tr_list(plans, errors, json_flag);
        return;
    };

    if len(plans) == 0 {
        if json_flag {
            let msg = if len(errors) > 0 { "discovery failed" }
                else if filter != "" && candidates > 0 { "no tests matched filter '" + filter + "'" }
                else { "no tests found" };
            let all = errors;
            let eb: [str] = [];
            for e in all { eb += "{\"file\":" + tr_jstr(e.file) + ",\"message\":" + tr_jstr(e.message) + "}"; };
            let out = "{\"ok\":false,\"files\":0,\"passed\":0,\"failed\":0,\"skipped\":0,\"blocked\":0,\"assertions\":0,\"duration_ms\":0,\"tests\":[],\"errors\":[" + join(eb, ",") + "],\"message\":" + tr_jstr(msg) + "}";
            println(out);
        } else {
            for e in errors {
                eprintln("ERROR " + e.file);
                tr_print_indented(e.message, "  ");
            };
            if len(errors) == 0 {
                if filter != "" { eprintln("ycc test: no tests matched filter '", filter, "'"); }
                else { eprintln("ycc test: no tests found"); };
            };
        };
        exit(1);
    };

    let p = progress.new_progress(mode, json_flag, colors);
    let scratch = tr_make_scratch();
    if scratch == "" {
        eprintln("ycc test: cannot create a temporary directory");
        exit(1);
    };
    if !tr_shell_arg_safe(scratch) {
        tr_cleanup(scratch, []);
        eprintln("ycc test: temporary path contains characters unsafe for the shell");
        exit(1);
    };
    let temps: [str] = [];
    let cov_inv = "";
    if cov_flag {
        cov_inv = scratch + "/inventory";
        temps += cov_inv;
        let extras: [str] = [];
        for plan in plans {
            if !plan.implicit { extras += plan.file; };
        };
        if !cov.prepare(cov_inv, "", extras) {
            tr_cleanup(scratch, temps);
            eprintln("ycc test: coverage inventory failed");
            exit(1);
        };
    };

    let files: [TRFile] = [];
    if p.mode != "summary" {
        for plan in plans {
            for sc in plan.scopes { progress.register(p, sc.id, sc.group); }
        }
    }
    let index = 0;
    for plan in plans {
        if p.mode != "summary" {
            p.offset = 0; p.pending = "";
            p.current = plan.scopes[0].id;
            progress.draw(p);
        }
        let f = tr_run_file(plan, index, scratch, compiler, filter, timeout, cov_inv, temps, p);
        if p.mode != "summary" {
            for sc in f.scopes { progress.complete(p, sc.id, sc.status); }
        }
        files += f;
        index += 1;
    };
    if p.mode != "summary" { progress.finish_progress(p); }
    let duration_ms = (clock_us() - t0) / 1000;
    let c = tr_covered_total(files);
    let ok = tr_ok(files, errors, c);
    let cov_text = "";
    let cov_json = "";
    if cov_flag {
        let event_paths: [str] = [];
        let incomplete: [str] = [];
        for f in files {
            if fs.exists(f.event_path) { event_paths += f.event_path; };
            if f.error != "" || !f.done { incomplete += f.event_path; };
        };
        if json_flag { cov_json = cov.finish_json(cov_inv, event_paths, incomplete); }
        else { cov_text = cov.finish(cov_inv, event_paths, incomplete); };
    };
    tr_cleanup(scratch, temps);
    if json_flag {
        tr_json(files, errors, c, duration_ms, ok, cov_json);
    } else {
        tr_terminal(files, errors, c, duration_ms, cov_text, p, ok);
    };
    if !ok { exit(1); };
};
