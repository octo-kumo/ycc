// yc.y -- the compilers under test, and the comparisons every suite makes.
//
// The toolchain is one implementation twice over (PORTING.md): CYCC is the C
// copy, YREF the blessed reference, YCC the built compiler. Every comparison
// here asks the two copies to agree: byte-identical binaries, the same
// warnings, the same behaviour.
import fs;
import env;
import io;
import yt;

let ROOT = "";
let CYCC = "";
let YREF = "";
let YCC = "";
// `make dev` points all roles at ynew. Run independent checks once per
// executable; parity checks below still build and compare both outputs.
let DRIVERS: [str] = [];
let CHECKERS: [str] = [];
let PROG_MEM_KB = 0;

def abs_path(p: str) -> str {
    if (p.starts_with("/")) { p } else { ROOT + "/" + p }
};

def init() {
    ROOT = (if let { value: _v } = (env.cwd()) { some(_v) } else { none })!;
    CYCC = abs_path(yt.env("CYCC", "cycc"));
    YREF = abs_path(yt.env("YREF", "refs/ycc.ref"));
    YCC = abs_path(yt.env("YCC", "ycc"));
    DRIVERS = set{ YCC, CYCC }.to_array();
    CHECKERS = set{ CYCC, YREF }.to_array();
    yt.COMPILERS = set{ CYCC, YREF, YCC }.to_array();
    PROG_MEM_KB = yt.num(yt.env("YPROG_MEM_KB", ""), yt.MEM_KB);
    // Sanitizers reserve terabytes of virtual memory.
    foreach (s in ["asan", "msan", "ubsan"]) {
        if ((CYCC + YREF + YCC).contains(s)) {
            yt.SCALE = yt.num(yt.env("YTIMEOUT_SCALE", "15"), 15);
            yt.MEM_KB = 0;
        };
    };
};

def have_ycc() -> bool { fs.is_file(YCC) };

/** The path below ROOT, for a case name. */
def rel(p: str) -> str {
    if (p.starts_with(ROOT + "/")) { p[ROOT.length + 1:] } else { p }
};

/** `compiler flags... -o out file`, stdout and stderr together. */
def compile(compiler: str, flags: [str], file: str, out: str, secs: long) -> yt.Res {
    let c = yt.cmd([compiler, "--gc=auto"] + flags + ["-o", out, file]);
    c.merge = true;
    c.timeout = secs * yt.SCALE;
    yt.run(c)
};

/** Run a built program: `secs` timeout, stdin from `stdin` ("" = /dev/null), output merged. */
def run_bin(bin: str, args: [str], stdin: str, secs: long) -> yt.Res {
    let c = yt.cmd([bin] + args);
    c.merge = true;
    c.stdin = stdin;
    c.timeout = secs;
    c.mem_kb = PROG_MEM_KB;
    yt.run(c)
};

def bar(s: str) -> str { yt.clip(s, 200) };

/** One file through both copies; both reject alike, or both emit the same bytes and warnings. */
def port_check(file: str, flags: [str], tag: str, gap: bool) {
    let name = rel(file) + (if (tag != "") { " (" + tag + ")" } else { "" });
    let br = yt.tmp("ref");
    let bc = yt.tmp("cop");
    // Test both emitters, never an image or function cached by a prior pass.
    let direct = ["--no-cache"] + flags;
    let r = compile(YREF, direct, file, br, 300);
    let c = compile(CYCC, direct, file, bc, 300);
    if (r.code == 1 && c.code == 1) {
        yt.check(name + " (rejected by both)", r.out == c.out,
            "rejected by both, with different diagnostics: reference '" + bar(r.out) + "', copy '" + bar(c.out) + "'");
    } else if (r.code != 0 || c.code != 0) {
        yt.fail(name, "reference exit=" + r.code as str + ", copy exit=" + c.code as str + ": " + bar(c.out));
    } else if (!yt.same_file(br, bc)) {
        if (gap) {
            yt.skip(name, "imports net/tui/http/tls/x11/audio: raw syscalls in a packed unit, a known PE gap");
        } else {
            yt.fail(name, "binaries differ: reference=" + yt.size(br) as str + " bytes, copy="
                + yt.size(bc) as str + " bytes");
        };
    } else if (r.out != c.out) {
        yt.fail(name, "different warnings: reference '" + bar(r.out) + "', copy '" + bar(c.out) + "'");
    } else {
        yt.pass(name);
    };
    fs.remove_file(br);
    fs.remove_file(bc);
};

/** What run_parity found: agreement, and each side's exit and output. */
type Par = { ok: bool, ref_ec: str, ref_out: str, cpy_ec: str, cpy_out: str };

/** Compile with both copies and run both: identical binaries, warnings, output, and exit 0 or 1. */
def parity(file: str, flags: [str]) -> Par {
    let br = yt.tmp("ref");
    let bc = yt.tmp("cop");
    let r = compile(YREF, flags, file, br, 60);
    let c = compile(CYCC, flags, file, bc, 60);
    let p: Par = { ok: false, ref_ec: "cf" + r.code as str, ref_out: r.out, cpy_ec: "cf" + c.code as str, cpy_out: c.out };
    if (r.code == 0 && c.code == 0) {
        let same_bin = yt.same_file(br, bc);
        let rr = run_bin(br, [], "", 10);
        let rc = run_bin(bc, [], "", 10);
        p.ref_ec = rr.code as str;
        p.cpy_ec = rc.code as str;
        p.ref_out = rr.out;
        p.cpy_out = rc.out;
        p.ok = same_bin && r.out == c.out && rr.out == rc.out && rr.code == rc.code && (rr.code == 0 || rr.code == 1);
        if (rr.out != rc.out) {
            p.ref_out = "(output differs)\n" + rr.out;
            p.cpy_out = "(output differs)\n" + rc.out;
        };
        if (!same_bin) {
            p.ref_out = "(binaries differ between compilers)\n" + p.ref_out;
            p.cpy_out = "(binaries differ between compilers)\n" + p.cpy_out;
        };
        if (r.out != c.out) {
            p.ref_out = "(warnings differ between compilers)\n" + r.out + "\n" + p.ref_out;
            p.cpy_out = "(warnings differ between compilers)\n" + c.out + "\n" + p.cpy_out;
        };
    };
    fs.remove_file(br);
    fs.remove_file(bc);
    p
};

/** parity as a reported case. */
def parity_case(name: str, file: str, n: long) {
    let p = parity(file, []);
    yt.check(name, p.ok, "REF(ec=" + p.ref_ec + "): " + yt.clip(p.ref_out, n) + " / COPY(ec=" + p.cpy_ec + "): "
        + yt.clip(p.cpy_out, n));
};

/** Compile with the reference and run it: the compile's
warnings are dropped, a failed compile answers its diagnostics and exit 1. */
def ref_run(file: str, stdin: str, secs: long) -> yt.Res {
    let b = yt.tmp("rr");
    let r = compile(YREF, [], file, b, 60);
    if (r.code != 0) {
        return { code: 1, out: r.out, err: "", timed_out: r.timed_out, ms: r.ms, us: r.us };
    };
    let o = run_bin(b, [], stdin, secs);
    fs.remove_file(b);
    o
};

// A byte comparison needs the same embedded version as the built compiler.
def version_flags(compiler: str) -> [str] {
    let r = yt.exe2([compiler, "--version"]);
    let text = r.out.trim();
    if r.code == 0 && text.starts_with("ycc ") && len(text) > 4 {
        return ["-D", "YCC_VERSION=" + text[4:]]
    }
    return []
}

/** `compiler` (bare, no pack) with the pack stub and the std pack attached,
exactly as the Makefile's PACKSTUB does:
`base || STUB || LEN8 || "YCCSTUB1" || stdpack || LEN8 || "YCCPACK1"`.
false when any step failed (su_fixpoint and `ytest check` rebuild a compiler
this way and compare it with the built ./ycc). */
def attach_pack(compiler: str, out: str, builder: str = "") -> bool {
    let tool = if (builder == "") { compiler } else { builder };
    let stub = out + ".stub";
    let r = yt.exe2([tool, "--target=linux", "--gc=never", "-o", stub + ".x", ROOT + "/src/y/packstub.y"]);
    if (r.code != 0) { return false; };
    let a = yt.exe2([tool, "--target=linux", "--arch=aarch64", "--gc=never", "-o", stub + ".a", ROOT + "/src/y/packstub.y"]);
    if (a.code != 0) { return false; };
    let xn = yt.size(stub + ".x") as str;
    while (len(xn) < 8) { xn = "0" + xn; };
    yt.write(stub + ".head", "YCCSTB2!" + xn);
    if (!yt.concat(stub, [stub + ".head", stub + ".x", stub + ".a"])) { return false; };
    let pk = out + ".pack";
    let p = yt.exe2([tool, "--std-pack", pk]);
    if (p.code != 0) { return false; };
    let n = yt.size(stub) as str;
    while (len(n) < 8) { n = "0" + n; };
    yt.write(out + ".stublen", n + "YCCSTUB1");
    yt.concat(out, [compiler, stub, out + ".stublen", pk]) && (fs.set_mode(out, 0o755) is Ok<void>)
};

export { ROOT, CYCC, YREF, YCC, DRIVERS, CHECKERS, init, have_ycc, rel, abs_path, compile, run_bin, port_check, Par, parity,
    parity_case, ref_run, bar, version_flags, attach_pack, PROG_MEM_KB };
