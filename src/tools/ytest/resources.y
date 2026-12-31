// Separate, instrumented copies: heap probes must not affect timed code or
// instruction counts. Only standalone benchmark sources can be relocated.
import fs;
import yc;
import yt;
import measure as timing;

export { measure, peak }

// wait4 on the harness's own fork includes its pre-exec RSS high water
// (tens of MiB even for hello). GNU time forks from a small, fixed image.
def peak(args: [str], cwd: str, stdin = "") -> long {
    let rss = yt.tmp("rss");
    let r = timing.sample(["/usr/bin/time", "-f", "%M", "-o", rss] + args, cwd, "/dev/null/0", stdin);
    let kb = yt.num(yt.read(rss).trim(), -1);
    fs.remove_file(rss);
    r.code == 0 && kb > 0 ? kb : -1
}

def measure(report: timing.Report, compilers: [str], src: str, dir: str, gc: str) -> void {
    let name = timing.name_of(src);
    let compile: [long] = [];
    let run: [long] = [];
    let stdin = src[:len(src) - 2] + ".stdin";
    for i, cc in compilers {
        let bin = dir + "/rss" + i as str;
        compile += peak([cc] + timing.flags(cc) + [gc, "-o", bin, src], yc.ROOT);
        if gc != "--gc=never" {
            run += peak([bin], yt.tmp_dir("rss"), fs.is_file(stdin) ? stdin : "")
        }
    }
    timing.detail(report, name, "compile_rss_kib", compile[0], compile[1]);
    if !len(run) { return; }
    timing.detail(report, name, "run_rss_kib", run[0], run[1]);
    if !src.starts_with(yc.ROOT + "/bench/y/") { return; }
    if !heap(report, compilers, src, dir, gc) { timing.problem(report, name + ": missing heap probe") }
}

def heap(report: timing.Report, compilers: [str], src: str, dir: str, gc: str) -> bool {
    let probe = dir + "/heap.y";
    let suffix = "\nimport memstat as probe_mem;\n"
        + "let probe_used = probe_mem.used();\nlet probe_live = probe_mem.live();\n"
        + "eprintln(\"\\nYTEST_HEAP \", probe_used, \" \", probe_live);\n";
    yt.write(probe, yt.read(src) + suffix);
    let used: [long] = [];
    let live: [long] = [];
    for i, cc in compilers {
        let bin = dir + "/heap" + i as str;
        let build = timing.sample([cc] + timing.flags(cc) + [gc, "-o", bin, probe], dir, "/dev/null/0");
        if build.code != 0 { return false }
        let run = timing.sample([bin], yt.tmp_dir("heap"), "/dev/null/0");
        if run.code != 0 { return false }
        let line = run.err.last_index_of("\nYTEST_HEAP ");
        if line < 0 { return false }
        let values = yt.words(run.err[line:].trim());
        if len(values) != 3 { return false }
        used += yt.num(values[1], -1);
        live += yt.num(values[2], -1)
    }
    timing.detail(report, timing.name_of(src), "run_alloc_bytes", used[0], used[1]);
    timing.detail(report, timing.name_of(src), "last_gc_live_bytes", live[0], live[1]);
    true
}
