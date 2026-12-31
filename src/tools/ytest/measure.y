// Timings and deterministic metrics share a report, not a score.
import fs;
import math;
import random;
import yt;
import yc;
import benchstats;

export { Report, Row, begin, finish, problem, detail, workload, flags, gc_mode, fingerprint, sample, history, name_of, paired }

type Row = { program: str, metric: str, base: long, candidate: long, delta: str, interval: str, status: str }
type Report = { rows: [Row], errors: [str], raw: [str], dir: str, rng: random.Rng, inputs: [str], calibration: bool }

def fingerprint(file: str) -> str {
    let r = yt.exe(["sha256sum", file]);
    r.code == 0 && len(r.out) >= 64 ? r.out[:64] : ""
}

def begin(base: str, new: str, mode: str, rounds: long) -> Report {
    let seed = yt.num(yt.env("BENCH_SEED", ""), clock_us());
    let stamp = yt.exe(["date", "-u", "+%Y%m%dT%H%M%S.%NZ"]).out.trim();
    let dir = yc.ROOT + "/_check/compare/" + stamp + "-" + yt.getpid() as str;
    fs.make_dirs(dir);
    let r: Report = { rows: [], errors: [], raw: ["program\tmetric\tphase\tfirst\tbase_us\tnew_us"],
        inputs: ["program\tsha256\tgc\tpath"], dir, rng: random.seeded(seed), calibration: mode == "calibrate" };
    let a = fingerprint(base);
    let b = fingerprint(new);
    if !len(a) || !len(b) { r.errors += "cannot fingerprint compilers" }
    let meta = f"mode={mode}\nrounds={rounds}\nseed={seed}\nbase={base}\nnew={new}\nbase_sha256={a}\nnew_sha256={b}\n";
    yt.write(dir + "/manifest", meta);
    if yt.read(dir + "/manifest") != meta { r.errors += "cannot save manifest" }
    r
}

def problem(r: Report, message: str) -> void {
    r.errors += message;
    eprintln("FAILED: ", message)
}

def percent(ppm: long) -> str { f"{(ppm to float)! / 10000.0:.2f}%" }

def detail(r: Report, name: str, metric: str, b: long, n: long) -> void {
    if b < 0 || n < 0 { problem(r, name + ": missing " + metric); return; }
    let change = b == 0 ? "n/a" : percent(benchstats.delta(b, n));
    r.rows += { program: name, metric, base: b, candidate: n, delta: change, interval: "-", status: "observed" }
}

// Only complete runs participate. Print workload and compiler identities so a
// change of inputs or baseline cannot silently masquerade as a trend.
def history(filter: str) -> long {
    let root = yc.ROOT + "/_check/compare";
    let found = 0;
    let tracked = ["compile_us", "warm_us", "run_us", "text_bytes", "binary_bytes", "compile_Ir", "run_Ir"];
    println("run\tbase_sha\tnew_sha\tinput_sha\tprogram\tmetric\tbase\tnew\tdelta\t95%_median_CI\tstatus");
    for run in yt.ls(root) {
        let dir = root + "/" + run;
        if !yt.read(dir + "/status").starts_with("complete:") { continue }
        let ids: {str => str} = {};
        for line in yt.lines(yt.read(dir + "/manifest")) {
            let fields = line.split("=");
            if len(fields) == 2 && fields[0].ends_with("_sha256") && len(fields[1]) == 64 { ids[fields[0]] = fields[1][:12] }
        }
        let hashes: {str => str} = {};
        for line in yt.lines(yt.read(dir + "/inputs.tsv")) {
            let w = line.split("\t");
            if len(w) == 4 && len(w[1]) == 64 { hashes[w[0]] = w[1][:12] }
        }
        for line in yt.lines(yt.read(dir + "/metrics.tsv")) {
            let w = line.split("\t");
            if len(w) != 7 || !(w[1] in tracked) { continue }
            if len(filter) && !w[0].contains(filter) { continue }
            println(join([run, ids["base_sha256"] ?? "-", ids["new_sha256"] ?? "-", hashes[w[0]] ?? "-", line], "\t"));
            found++
        }
    }
    if !found { eprintln("no matching complete runs"); return 1 }
    0
}

def finish(r: Report) -> long {
    if !len(r.rows) { problem(r, "no comparable measurements") }
    let lines = ["program\tmetric\tbase\tnew\tdelta\t95%_median_CI\tstatus"];
    let changes = 0;
    let domains: {str => [long]} = {};
    println("program       metric                       base          new     change  paired 95% CI");
    for row in r.rows {
        lines += join([row.program, row.metric, row.base as str, row.candidate as str, row.delta, row.interval, row.status], "\t");
        if row.status != "observed" {
            let domain = row.metric == "compile_us" ? "cold compile" : row.metric == "run_us" ? "generated runtime"
                : row.metric == "warm_us" ? "warm compile" : "project builds";
            let counts = domains[domain] ?? [0, 0, 0];
            if row.status == "REGRESSION" { counts[0]++; changes++ }
            else if row.status == "WIN" { counts[1]++; changes++ }
            else { counts[2]++ }
            domains[domain] = counts
        }
        if row.status != "observed" || row.metric == "binary_bytes" || row.metric == "text_bytes" ||
            (row.base != row.candidate && !row.metric.starts_with("fn:") && !row.metric.starts_with("pass:")) {
            println(f"{row.program:<13} {row.metric:<19} {row.base:12} {row.candidate:12} {row.delta:>10}  {row.interval} {row.status}")
        }
    }
    for file, text in {"metrics.tsv": join(lines, "\n"), "pairs.tsv": join(r.raw, "\n"), "inputs.tsv": join(r.inputs, "\n")} {
        yt.write(r.dir + "/" + file, text + "\n");
        if yt.read(r.dir + "/" + file) != text + "\n" { problem(r, "cannot save " + file) }
    }
    let status = len(r.errors) > 0 ? "INCOMPLETE" : "complete";
    let summary = r.calibration
        ? f"{status}: A/A noise check, {changes} apparent changes, {len(r.errors)} errors"
        : f"{status}: {len(r.errors)} errors";
    let totals: [str] = [];
    for domain, counts in domains {
        let line = f"{domain}: {counts[0]} slower, {counts[1]} faster, {counts[2]} inconclusive";
        println(line);
        totals += line
    }
    let text = join([summary] + totals + r.errors, "\n") + "\n";
    yt.write(r.dir + "/status", text);
    if yt.read(r.dir + "/status") != text { problem(r, "cannot save status"); return 1 }
    println(summary, " (positive delta = more; ", yc.rel(r.dir), ")");
    len(r.errors) > 0 ? 1 : 0
}

def gc_mode(src: str) -> str { src == yc.ROOT + "/src/y/ycc.y" ? "--gc=never" : "--gc=auto" }

def flags(cc: str) -> [str] {
    let help = yt.run(yt.raw_cmd([cc, "--help"]));
    (help.out + help.err).contains("--no-cache") ? ["--no-cache"] : []
}

type Sample = { code: long, us: long, cpu: long, out: str, err: str }

// Blocking wait avoids polling slack. Use a fresh cwd for each program run.
def sample(args: [str], cwd: str, cache: str, stdin = "") -> Sample {
    let c = yt.raw_cmd(args);
    c.cwd = cwd;
    c.stdin = stdin;
    c.timeout = 0;
    c.alarm = 300;
    c.env = ["XDG_CACHE_HOME=" + cache];
    let p = yt.start(c);
    let v = yt.wait(p);
    { code: v.code, us: v.us, cpu: p.cpu_us, out: v.out, err: v.err }
}

type Task = { name: str, src: str, metric: str, commands: [[str]], caches: [str], runtime: bool }

def timing(r: Report, t: Task, rounds: long) -> bool {
    let bs: [long] = [];
    let ns: [long] = [];
    let cpu: [[long]] = [[], []];
    let target = 2;
    let first = 0;
    let pilot = 0;
    let previous = 0;
    let stem = t.src.ends_with(".y") ? t.src[:len(t.src) - 2] : t.src;
    let stdin = t.runtime && fs.is_file(stem + ".stdin") ? stem + ".stdin" : "";
    let oracle = t.runtime && fs.is_file(stem + ".expected");
    let expected = "";
    let errors = "";
    let i = 0;
    while i < target + 2 {
        // Randomize AB/BA in balanced two-pair blocks. The first block is
        // validation/warmup only and independently sets the sample count.
        first = i % 2 == 0 ? r.rng.below(2) : 1 - first;
        let times = [0, 0];
        for side in [first, 1 - first] {
            let cwd = t.runtime ? yt.tmp_dir("run") : yc.ROOT;
            let v = sample(t.commands[side], cwd, t.caches[side], stdin);
            if t.runtime { fs.remove_all(cwd) }
            let out = t.runtime ? benchstats.output(t.src, v.out) : v.out;
            if i == 0 && side == first {
                expected = oracle ? benchstats.output(t.src, yt.read(stem + ".expected")) : out;
                errors = v.err
            }
            if v.code != 0 || v.us <= 0 || out != expected || v.err != errors {
                let diff = out != expected ? yt.first_diff(expected, out) : yt.first_diff(errors, v.err);
                let why = v.code != 0 ? "exit " + v.code as str + " " + yt.clip(v.err + v.out, 300) : "output mismatch or invalid time: " + diff;
                problem(r, t.name + " " + t.metric + " " + (side == 0 ? "base" : "new") + ": " + why);
                return false
            }
            times[side] = v.us;
            if i >= 2 { cpu[side] += v.cpu }
        }
        let b = times[0];
        let n = times[1];
        let d = benchstats.delta(b, n);
        let phase = i < 2 ? "pilot" : "sample";
        r.raw += f"{t.name}\t{t.metric}\t{phase}\t{first}\t{b}\t{n}";
        if i >= 2 {
            let label = t.metric[:len(t.metric) - 3];
            r.raw += f"{t.name}\t{label}_cpu_us\tsample\t{first}\t{cpu[0][i - 2]}\t{cpu[1][i - 2]}"
        }
        if i < 2 {
            pilot += b + n;
            if i == 1 { target = benchstats.count(rounds, pilot, math.abs(previous - d)) }
            previous = d
        } else { bs += b; ns += n }
        i++
    }
    paired(r, t.name, t.metric, bs, ns);
    let label = t.metric[:len(t.metric) - 3];
    detail(r, t.name, label + "_cpu_us", benchstats.median(cpu[0]), benchstats.median(cpu[1]));
    true
}

def paired(r: Report, name: str, metric: str, bs: [long], ns: [long]) -> void {
    let ratios: [long] = [];
    for i, b in bs { ratios += benchstats.delta(b, ns[i]) }
    let ci = benchstats.summarize(ratios);
    r.rows += { program: name, metric, base: benchstats.median(bs), candidate: benchstats.median(ns),
        delta: percent(ci.change), interval: "[" + percent(ci.low) + ", " + percent(ci.high) + "]", status: ci.verdict }
}

def name_of(src: str) -> str {
    if gc_mode(src) == "--gc=never" { return "self" }
    let name = yc.rel(src);
    if name.starts_with("bench/y/") { name = name[8:] }
    name.ends_with(".y") ? name[:len(name) - 2] : name
}

def workload(r: Report, compilers: [str], src: str, rounds: long, warm: bool) -> bool {
    let gc = gc_mode(src);
    let bootstrap = gc == "--gc=never";
    let name = name_of(src);
    let digest = fingerprint(src);
    if !len(digest) { problem(r, "missing source: " + src); return false }
    let dir = yt.tmp_dir("pair");
    defer fs.remove_all(dir);
    let bins = [dir + "/base", dir + "/next"];
    let caches = [dir + "/cache0", dir + "/cache1"];
    let commands: [[str]] = [];
    let args: [[str]] = [];
    for i, cc in compilers {
        let tail = [gc, "-o", bins[i], src];
        commands += [[cc] + flags(cc) + tail];
        args += [[cc] + tail]
    }
    r.inputs += f"{name}\t{digest}\t{gc}\t{src}";
    // Pre-cache references don't understand --no-cache. A non-directory
    // cache root also prevents persistent image reads/writes for those builds.
    let off = ["/dev/null/0", "/dev/null/1"];
    let task: Task = { name, src, metric: "compile_us", commands, caches: off, runtime: false };
    if !timing(r, task, rounds) { return false }
    let sizes = [yt.size(bins[0]), yt.size(bins[1])];
    if sizes[0] <= 0 || sizes[1] <= 0 { problem(r, name + ": missing executable"); return false }
    if !bootstrap {
        let run: Task = { name, src, metric: "run_us", commands: [[bins[0]], [bins[1]]], caches: off, runtime: true };
        if !timing(r, run, rounds) { return false }
    }
    detail(r, name, "binary_bytes", sizes[0], sizes[1]);
    if warm {
        for i, cc in compilers {
            fs.copy(bins[i], bins[i] + ".cold");
            for j in 0..2 {
                let v = sample([cc, "--build-plan"] + args[i][1:], yc.ROOT, caches[i]);
                if v.code != 0 || (j == 1 && !v.err.contains(" image hit ")) || !yt.same_file(bins[i], bins[i] + ".cold") {
                    problem(r, name + ": warm cache unsupported or incorrect on " + cc);
                    return true
                }
            }
        }
        let hit: Task = { name, src, metric: "warm_us", commands: args, caches, runtime: false };
        if !timing(r, hit, rounds) { return false }
        for bin in bins {
            if !yt.same_file(bin, bin + ".cold") {
                problem(r, name + ": cached executable changed during sampling");
                return false
            }
        }
    }
    true
}
