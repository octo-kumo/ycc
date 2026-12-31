// Exercise the real compiler with isolated artifacts and a deterministic oracle.
import env;
import yt from "../../src/tools/ytest/yt.y";

yt.init();
let root = match env.cwd() { { value } => value, { error } => "" };
let cc = root + "/ynew";
let d = yt.tmp_dir("comparison");
let src = d + "/probe.y";
def compare(mode: str, rounds = "6") -> yt.Res {
    let c = yt.raw_cmd([root + "/ytest", "compare", cc, cc, mode, rounds, src]);
    c.cwd = d;
    c.env = ["BENCH_MATCH=", "BENCH_SEED=42"];
    yt.run(c)
}
yt.write(src, "println(readline() ?? \"missing\")\n");
yt.write(d + "/probe.stdin", "hello\n");
yt.write(d + "/probe.expected", "hello\n");
let good = compare("calibrate");
assert good.code == 0, good.out + good.err
let dir = d + "/_check/compare/";
let runs = yt.ls(dir);
assert len(runs) == 1
let report = dir + runs[0];
let metrics = yt.read(report + "/metrics.tsv");
assert metrics.contains("compile_us")
assert metrics.contains("run_us")
assert metrics.contains("text_bytes")
assert metrics.contains("pass:total:us")
assert !metrics.contains("fn:")
let raw = yt.read(report + "/pairs.tsv");
assert raw.contains("\tpilot\t")
assert raw.contains("\tsample\t")
let base_first = 0;
let new_first = 0;
for line in yt.lines(raw) {
    if line.contains("\tcompile_us\tsample\t0\t") { base_first++ }
    if line.contains("\tcompile_us\tsample\t1\t") { new_first++ }
}
assert base_first >= 3
assert base_first == new_first
assert compare("history").code == 0
assert compare("quick", "0").code == 2
yt.write(d + "/probe.expected", "wrong\n");
let invalid = compare("quick");
assert invalid.code == 1
assert invalid.err.contains("output mismatch")
assert invalid.out.contains("INCOMPLETE")
assert !invalid.out.contains("compile_us")
def corpus() -> yt.Res {
    let c = yt.raw_cmd([root + "/ytest", "corpus-diff", cc, cc, src]);
    c.cwd = d;
    yt.run(c)
}
assert corpus().code == 1
yt.write(d + "/probe.expected", "hello\n");
assert corpus().code == 0
yt.write(src, "bad syntax!\n");
assert corpus().code == 1
yt.write(src, "exit(1)\n");
assert compare("quick").code == 1
yt.cleanup()
