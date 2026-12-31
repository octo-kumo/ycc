// compare_corpus.y -- compare two compilers over the correctness corpus.
//
// Every file is compiled with BASE and NEW in private directories with private
// compiler caches (an empty XDG_CACHE_HOME per invocation, so a reference
// predating --no-cache still compiles cold), then a successful program runs in
// fresh directories of its own.  Fixture contracts (flags, stdin, memory-kb,
// scratch, .expected, .exit, expect-error and expect-warning) are honoured.
// Compiler diagnostics, stdout and stderr are kept as separate streams.
//
// Semantic differences fail the report.  Machine-code differences whose
// observed behavior matches are reported as limited evidence (one input is
// not proof of equivalent behavior).  When the compiler itself changes,
// its new image is only smoke-compared, and that is labelled limited too.
import fs;
import path;
import yt;
import yc;
import benchstats;
import su_native;
import measure;

export { Report, compare };

type Report = { text: str, failed: bool };
type Marker = { line: long, text: str };

type Contract = {
    native: bool,
    negative: bool,
    flags: [str],
    scratch: bool,
    inputs: str,
    stdin: str,
    memory: long,
    errors: [Marker],
    warnings: [Marker],
    has_expected: bool,
    expected: str,
    exit_known: bool,
    expected_exit: long,
    self_compile: bool,
    bench: bool,
};

// Work from the repository root, like the native fixture harness.
let NATIVE_DIR = "";
let BENCH_DIR = "";

def markers_of(src: str, marker: str) -> [Marker] {
    let rows: [Marker] = [];
    for item in su_native.markers(src, marker) {
        let split = item.index_of(":");
        rows += { line: yt.num(item[:split], -1), text: item[split + 1:] }
    }
    rows
}

def contract_of(src: str) -> Contract {
    let name = path.basename(src);
    let dir = path.dirname(src);
    let text = yt.read(src);
    let native = dir == NATIVE_DIR && (name.starts_with("t") || name.starts_with("e"));
    let flags: [str] = [];
    let scratch = false;
    let memory = yc.PROG_MEM_KB;
    foreach (line in text.split("\n")) {
        if (line.starts_with("// flags: ") && flags.length == 0) {
            foreach (f in line[10:].split(" ")) {
                if (f != "") { flags += f; };
            };
        };
        if (line.starts_with("// scratch")) { scratch = true; };
        if (line.starts_with("// memory-kb: ")) { memory = yt.num(line[14:], memory); };
    };
    let errors = markers_of(text, "// expect-error: ");
    let warnings = markers_of(text, "// expect-warning: ");
    let base = if (src.ends_with(".y")) { src[0:src.length - 2] } else { src };
    let has_expected = fs.is_file(base + ".expected");
    let expected = if (has_expected) { yt.read(base + ".expected") } else { "" };
    let has_exit = fs.is_file(base + ".exit");
    let expected_exit = if (has_exit) { yt.num(yt.read(base + ".exit").trim(), 0) } else { 0 };
    let stdin = if (fs.is_file(base + ".stdin")) { base + ".stdin" } else { "" };
    let bench = dir == BENCH_DIR;
    let negative = errors.length > 0 || (native && name.starts_with("e"));
    let self_compile = src == yc.ROOT + "/src/y/ycc.y";
    { native, negative, flags, scratch, stdin, inputs: text,
      memory: memory, errors: errors, warnings: warnings, has_expected: has_expected,
      expected: expected, exit_known: native || has_expected || has_exit || bench,
      expected_exit: expected_exit, self_compile: self_compile, bench: bench }
};

// Fresh cache and output directory for one compile; old references without
// --no-cache still never share or reuse a cached image.
def compile_prog(compiler: str, src: str, ct: Contract, dir: str, cache_flags: [str]) -> yt.Res {
    fs.make_dirs(dir);
    fs.make_dirs(dir + "/cache");
    let gc = if ct.self_compile { "--gc=never" } else { "--gc=auto" };
    let arg = if ct.negative { path.basename(src) } else { src };
    let argv = [compiler] + cache_flags + [gc] + ct.flags + ["-o", dir + "/out", arg];
    let c = yt.raw_cmd(argv);
    c.cwd = if ct.negative { path.dirname(src) } else { yc.ROOT };
    c.timeout = (if ct.self_compile { 300 } else { 60 }) * yt.SCALE;
    c.env = ["XDG_CACHE_HOME=" + dir + "/cache", "NO_COLOR=1"];
    yt.run(c)
};

// ── running ────────────────────────────────────────────────────────────

def run_prog(bin: str, ct: Contract, run_dir: str, merged: bool, secs: long) -> yt.Res {
    fs.remove_all(run_dir);
    fs.make_dirs(run_dir);
    // Only native read-only fixtures have repository-relative inputs. Copy
    // their data, not writable links to the checkout, into each fresh cwd.
    if ct.native && !ct.scratch {
        for input in ["src/y/std/fs.y", "test/data/zlib/fixtures.bin", "test/data/audio/fixtures.bin", "test/data/img/fixtures.bin"] {
            if ct.inputs.contains("\"" + input + "\"") {
                fs.make_dirs(run_dir + "/" + path.dirname(input));
                fs.copy(yc.ROOT + "/" + input, run_dir + "/" + input)
            }
        }
    }
    let c = yt.raw_cmd([bin]);
    c.cwd = run_dir;
    c.stdin = ct.stdin;
    c.timeout = secs * yt.SCALE;
    c.mem_kb = ct.memory;
    c.merge = merged;
    c.env = ["NO_COLOR=1"];
    yt.run(c)
};

def failure(r: yt.Res) -> str {
    if r.timed_out { return "timeout" }
    if r.code < 0 || r.code >= 128 { return "crash (exit " + r.code as str + ")" }
    ""
}

// ── contract checks ────────────────────────────────────────────────────

def warning_problem(markers: [Marker], r: yt.Res) -> str {
    let warns: [str] = [];
    foreach (l in (r.out + "\n" + r.err).split("\n")) {
        if (l.contains(": warning: ")) { warns += l; };
    };
    foreach (m in markers) {
        let at = m.line as str + ":";
        let found = false;
        foreach (w in warns) {
            if (w.contains(m.text) && w.starts_with(at)) { found = true; };
        };
        if (!found) {
            return "no warning '" + m.text + "' on line " + m.line as str + " (got: " + yt.clip(join(warns, "\n"), 300) + ")";
        };
    };
    if (warns.length != markers.length) {
        return "unmarked warnings (got: " + yt.clip(join(warns, "\n"), 300) + ")";
    };
    ""
};

def error_problem(markers: [Marker], r: yt.Res) -> str {
    let all = r.err + "\n" + r.out;
    foreach (m in markers) {
        if (!all.contains(m.text)) {
            return "missing error '" + m.text + "' (got: " + yt.clip(all, 400) + ")";
        };
    };
    ""
};

// The fixture's .expected is observed with stderr merged into stdout by the
// native harness.  Keep the separate-stream run as the primary evidence; only
// when stderr is non-empty and could change interleaving run the merged check.
def contract_problem(ct: Contract, bin: str, r: yt.Res, run_dir: str, secs: long) -> str {
    if ct.native && !ct.has_expected { return "missing .expected fixture" }
    if (ct.exit_known && r.code != ct.expected_exit) {
        return "exit " + r.code as str + ", want " + ct.expected_exit as str;
    };
    if (!ct.has_expected) { return ""; };
    if (r.err == "") {
        if (r.out == ct.expected) { return ""; };
        return "output differs: " + yt.first_diff(ct.expected, r.out);
    };
    let m = run_prog(bin, ct, run_dir, true, secs);
    if (m.timed_out) { return "merged run timed out"; };
    if (m.code > 128 || m.code < 0) { return "merged run crashed (exit " + m.code as str + ")"; };
    if (ct.exit_known && m.code != ct.expected_exit) {
        return "merged exit " + m.code as str + ", want " + ct.expected_exit as str;
    };
    if (m.out != ct.expected) { return "merged output differs: " + yt.first_diff(ct.expected, m.out); };
    ""
};

// A changed self image is a pack-less compiler. Give it the same source
// libraries on each side, then check an independent program with an oracle.
def smoke(cc: str, dir: str) -> str {
    for sub in ["std", "rt", "kernel", "arch"] {
        let from = yt.cz(yc.ROOT + "/src/y/" + sub);
        let to = yt.cz(dir + "/" + sub);
        if syscall(88, &from[0], &to[0]) != 0 { return "cannot stage " + sub }
    }
    let src = dir + "/probe.y";
    yt.write(src, "let xs = [1,2,3,4,5]; let n = 0; for x in xs { n += x }; println(n)\n");
    let build = yt.raw_cmd([cc, "--gc=never", "-o", dir + "/probe", src]);
    build.env = ["XDG_CACHE_HOME=" + dir + "/smoke-cache"];
    let c = yt.run(build);
    if c.code != 0 { return "smoke compile failed: " + yt.clip(c.err + c.out, 300) }
    let run = yt.raw_cmd([dir + "/probe"]);
    run.cwd = dir;
    let v = yt.run(run);
    if v.code != 0 || v.out != "15\n" || len(v.err) { return "smoke output or exit differs" }
    ""
}

type Observation = { error: str, diagnostics: str, changed: bool, note: str }

def difference(a: yt.Res, b: yt.Res) -> str {
    if a.code != b.code { return f"exit {a.code} -> {b.code}" }
    if a.out != b.out { return "stdout " + yt.first_diff(a.out, b.out) }
    if a.err != b.err { return "stderr " + yt.first_diff(a.err, b.err) }
    ""
}

def examine(src: str, cc: [str], flags: [[str]], d: str, obs: Observation) -> str {
    if !fs.is_file(src) { return "missing source" }
    let ct = contract_of(src);
    let dirs = [d + "/b", d + "/n"];
    let a = compile_prog(cc[0], src, ct, dirs[0], flags[0]);
    let b = compile_prog(cc[1], src, ct, dirs[1], flags[1]);
    obs.diagnostics = difference(a, b);
    for i, v in [a, b] {
        let why = failure(v);
        if len(why) { return f"compile side {i}: {why}" }
        if v.code == 0 && yt.size(dirs[i] + "/out") <= 0 { return f"compile side {i}: missing output" }
    }
    if ct.negative {
        if b.code == 0 { return "compile: expected rejection" }
        if a.code == 0 { obs.note = "base accepted negative fixture" }
        return error_problem(ct.errors, b)
    }
    if b.code != 0 {
        // The audit corpus includes malformed programs, and test-only units
        // may not be standalone executables. Do not mistake parity for a run.
        let fixture = src.starts_with(yc.ROOT + "/test/y/audit/") || src.starts_with(NATIVE_DIR + "/");
        if a.code == b.code && fixture && !ct.native && !ct.has_expected {
            obs.note = "both rejected";
            return ""
        }
        return "compile: new rejected: " + yt.clip(b.err + b.out, 300)
    }
    if ct.native || ct.self_compile || len(ct.warnings) > 0 {
        let why = warning_problem(ct.warnings, b);
        if len(why) { return "diagnostic: " + why }
    }
    let have_base = a.code == 0;
    if !have_base {
        if !ct.has_expected { return "compile: base rejected; no output oracle: " + yt.clip(a.err + a.out, 180) }
        obs.note = "base rejected; checked new against fixture"
    }
    let bins = [dirs[0] + "/out", dirs[1] + "/out"];
    obs.changed = have_base && !yt.same_file(bins[0], bins[1]);
    if ct.self_compile {
        if obs.changed {
            for i in 0..2 {
                let why = smoke(bins[i], dirs[i]);
                if len(why) { return "self: " + why }
            }
            obs.note = "self smoke matched, not a full bootstrap"
        }
        return ""
    }
    // Network peers require the net suite's port and counterpart.
    if src.starts_with(yc.ROOT + "/test/y/net/") {
        obs.note = "compile only; net suite owns the protocol";
        return ""
    }
    if !obs.changed && !ct.exit_known { return "" }
    let secs = ct.bench ? 60 : 20;
    let runs: [yt.Res] = [];
    for i in 0..2 {
        if i == 0 && !have_base { continue }
        let v = run_prog(bins[i], ct, dirs[i] + "/run", false, secs);
        let why = failure(v);
        if len(why) { return f"run side {i}: {why}" }
        let mismatch = contract_problem(ct, bins[i], v, dirs[i] + "/merged", secs);
        if src == NATIVE_DIR + "/t10_filewrite.y" &&
            yt.read(dirs[i] + "/run/ynative_test.txt") != yt.read(NATIVE_DIR + "/t10_filewrite.file") {
            return f"behavior side {i}: output file differs"
        }
        if len(mismatch) { return f"behavior side {i}: {mismatch}" }
        if ct.bench { v.out = benchstats.output(src, v.out) }
        runs += v
    }
    if have_base {
        let diff = difference(runs[0], runs[1]);
        if len(diff) { return "behavior: " + diff }
        if obs.changed { obs.note = "observed output matched on one input" }
    }
    ""
}

def default_files() -> [str] {
    let all = yt.tree(yc.ROOT + "/test/y", ".y") + yt.tree(yc.ROOT + "/src/y/test", ".y");
    let keep: [str] = [];
    for f in all {
        if !f.contains("/test/y/ycc/overlay/") && !yt.is_variant(f) { keep += f }
    }
    keep + yt.files(BENCH_DIR, "", ".y") + [yc.ROOT + "/src/y/ycc.y"]
}

def compare(base: str, new: str, files: [str], jobs: long) -> Report {
    NATIVE_DIR = yc.ROOT + "/test/y/native";
    BENCH_DIR = yc.ROOT + "/bench/y";
    let fl = len(files) > 0 ? files : default_files();
    let cc = [yc.abs_path(base), yc.abs_path(new)];
    let flags = [measure.flags(cc[0]), measure.flags(cc[1])];
    // A fixed header crosses par_map's string-only worker boundary. Even a
    // clean comparison needs a header: an empty worker result is a failure.
    let results = yt.par_map(len(fl), jobs < 1 ? 1 : jobs, (i: long) => {
        let d = yt.tmp_dir("cmp");
        let f = yc.abs_path(fl[i]);
        let o: Observation = { error: "", diagnostics: "", changed: false, note: "" };
        o.error = examine(f, cc, flags, d, o);
        fs.remove_all(d);
        let tags = (len(o.error) > 0 ? "F" : "-") + (len(o.diagnostics) > 0 ? "D" : "-")
            + (o.changed ? "C" : "-") + (len(o.note) > 0 ? "L" : "-");
        let lines: [str] = [];
        let name = yc.rel(f);
        if len(o.error) { lines += "DIFF failed " + name + ": " + o.error }
        if len(o.diagnostics) { lines += "DIFF diagnostic " + name + ": " + o.diagnostics }
        if o.changed || len(o.note) { lines += (o.changed ? "DIFF code " : "LIMIT ") + name + ": " + o.note }
        tags + "\n" + join(lines, "\n")
    });
    let lines: [str] = [];
    let failed = 0;
    let diagnostic = 0;
    let code = 0;
    let limited = 0;
    for i, row in results {
        if len(row) < 5 || row[4] != 10 {
            failed++;
            lines += "DIFF worker failed " + fl[i] + ": " + yt.clip(row, 200);
            continue
        }
        let tags = row[:4];
        if tags.contains("F") { failed++ }
        if tags.contains("D") { diagnostic++ }
        if tags.contains("C") { code++ }
        if tags.contains("L") { limited++ }
        if len(row) > 5 { lines += row[5:] }
    }
    lines += f"{len(fl)} programs: {failed} failed, {diagnostic} diagnostic changes, {code} code changes, {limited} limited evidence";
    { text: join(lines, "\n"), failed: failed > 0 || len(results) != len(fl) || !len(fl) }
}

