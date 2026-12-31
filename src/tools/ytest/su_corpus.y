// su_corpus.y -- the regression corpora: examples, audit, ycc-units,
// native-examples.
//
// examples: every test/y/examples/*.y, the same binary from both copies and the
//   same behaviour (yc.parity).
// audit: the adversarial edge cases in test/y/audit; parity, except the few
//   both copies must reject (REJECT, each with its reason).
// ycc-units: schedule one standard test worker per file with the current
//   compiler. The comparison reference may predate the test language.
// native-examples: the examples built by ./ycc print what the reference's build
//   prints.
import fs;
import path;
import yt;
import yc;

def examples() -> [yt.Case] {
    let cs: [yt.Case] = [];
    foreach (f in yt.files(yc.ROOT + "/test/y/examples", "", ".y")) {
        let name = path.basename(f);
        cs += yt.case_of("examples", name, () => yc.parity_case(name, f, 200));
    };
    cs
};

// Inputs both copies must refuse; anything else in test/y/audit is parity.
let REJECT = [
    "t04_unterminated_str.y",
    "t03_int_overflow.y",     // a literal wider than 64 bits is a compile-time rejection
    "t22_map_missing_key.y",  // a missing dynamic key is a compile-time rejection
    "t50_cons_nonarr.y",      // '::' needs an array on the right (static)
    "t62_chained_idx.y",      // chained index into a non-array stays a static error
    "t28_push.y",             // `x += 4` is a statement, not a value
    "t06_div_by_zero.y",      // 'array / number' is a static error
];

def audit_reject(name: str, f: str) {
    let r = yc.ref_run(f, "", 10);
    let b = yt.tmp("bin");
    let c = yc.compile(yc.CYCC, [], f, b, 60);
    fs.remove_file(b);
    yt.check(name + " (both reject malformed input)", r.code == 1 && c.code != 0,
        "expected both compilers to reject (refec=" + r.code as str + " copycompileec=" + c.code as str + ")");
};

def audit() -> [yt.Case] {
    let cs: [yt.Case] = [];
    foreach (f in yt.files(yc.ROOT + "/test/y/audit", "t", ".y")) {
        let name = path.basename(f);
        let rej = false;
        foreach (x in REJECT) {
            if (x == name) { rej = true; };
        };
        if (rej) {
            cs += yt.case_of("audit", name, () => audit_reject(name, f));
        } else {
            cs += yt.case_of("audit", name, () => yc.parity_case(name, f, 160));
        };
    };
    cs
};

def unit(name: str, f: str) {
    // Bound the worker: a quadratic copy in the emitter once
    // took test_all_imports.y to tens of GB.
    let c = yt.cmd([yc.YCC, "test", "--timeout", (60 * yt.SCALE) as str, yc.rel(f)]);
    c.merge = true;
    c.timeout = 80 * yt.SCALE;
    let kb = yt.num(yt.env("UNIT_MEM_KB", "1572864"), 1572864);
    c.env = ["YTEST_WORKER_MEM_KB=" + kb as str];
    let r = yt.run(c);
    yt.check(name, r.code == 0 && !r.timed_out,
        if r.timed_out { "test worker timed out" } else { yt.clip(r.out, 4096) });
};

def ycc_units() -> [yt.Case] {
    let cs: [yt.Case] = [];
    foreach (f in yt.files(yc.ROOT + "/src/y/test", "", ".y")) {
        let name = path.basename(f);
        cs += yt.case_of("ycc-units", name, () => unit(name, f));
    };
    cs
};

def native_example(name: str, f: str) {
    let b = yt.tmp("bin");
    let r = yc.compile(yc.YCC, [], f, b, 120);
    if (r.code != 0) {
        yt.fail(name, "ycc rejected it: " + yt.first_line(r.out));
        return;
    };
    let built = yc.run_bin(b, [], "", 10);
    fs.remove_file(b);
    let ref = yc.ref_run(f, "", 10);
    if (built.code > 1) {
        yt.fail(name, "ycc-built binary exited " + built.code as str + " (crash?): " + yt.clip(built.out, 200));
    } else {
        yt.check(name, built.out == ref.out, "REF(ec=" + ref.code as str + "): " + yt.clip(ref.out, 200)
            + " / BUILT(ec=" + built.code as str + "): " + yt.clip(built.out, 200));
    };
};

def native_examples() -> [yt.Case] {
    let cs: [yt.Case] = [];
    foreach (f in yt.files(yc.ROOT + "/test/y/examples", "", ".y")) {
        let name = path.basename(f);
        cs += yt.case_of("native-examples", name, () => native_example(name, f));
    };
    cs
};

export { examples, audit, ycc_units, native_examples };
