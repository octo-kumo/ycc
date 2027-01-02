// su_ycc.y -- the built compiler as a program: what it prints, where, and with
// which exit, compared between ./ycc and the C copy wherever both can run.
import fs;
import img;
import path;
import yt;
import yc;

def base(p: str) -> str { path.basename(p) };

// A compile/run in `dir` (`cwd`), stdout and stderr together.
def in_dir(dir: str, argv: [str], secs: long) -> yt.Res {
    let c = yt.cmd(argv);
    c.cwd = dir;
    c.merge = true;
    c.timeout = secs * yt.SCALE;
    yt.run(c)
};

// Each program compiled by the reference prints what the ycc-built binary prints.
let SELF_HOSTED = [
    "def f(n: long) -> long { if (n < 2) { n } else { self(n-1) + self(n-2) } }; println(f(10));",
    "let m = 0; let i = 1; while (i <= 10) { m = m + i; i = i + 1; }; println(m);",
    "def add(a: long, b: long) -> long { a + b }; println(add(20, 22));",
    "def outer() -> long { def h(x: long) -> long { x * 2 }; h(21) }; println(outer());",
];

def self_hosted(prog: str) {
    let f = yt.tmp("sh") + ".y";
    yt.write(f, prog + "\n");
    let r = yc.ref_run(f, "", 10 * yt.SCALE);
    let b = yt.tmp("bin");
    let c = yc.compile(yc.YCC, [], f, b, 120);
    let y = if (c.code == 0) { yc.run_bin(b, [], "", 10).out } else { "(ycc failed)" };
    yt.check("self-hosted: " + prog[0:40] + "...", r.out == y, "reference: " + r.out + " / self-built ycc: " + y);
};

// test/y/examples/ysh.y's `eval` shells out to the `ycc` beside the ysh binary;
// the examples suite runs ysh at EOF, so this is the only place it is driven.
def ysh() {
    let d = yt.tmp_dir("ysh");
    let ln = yt.cz(yc.YCC);
    let to = yt.cz(d + "/ycc");
    syscall(88, &ln[0], &to[0]);
    let c = yc.compile(yc.YCC, [], yc.ROOT + "/test/y/examples/ysh.y", d + "/ysh", 120);
    let ok = "(ycc failed on ysh.y)";
    if (c.code == 0) {
        ok = in_dir(d, [d + "/ysh", "-c", "eval println(6 * 7)"], 60).out;
    };
    fs.remove_all(d);
    yt.check("ysh eval compiles and runs through ycc", ok.trim() == "42", "got: " + yt.clip(ok, 300));
};

// Warnings (lint.y): on stderr, an import's as its path from the main file's
// directory, the main file's own bare; the build goes on. --warnings=none drops
// them without changing a byte, and --emit=asm keeps them out of the listing.
def warnings(cc: str) {
    let tag = base(cc);
    let d = yt.tmp_dir("warn");
    fs.make_dirs(d + "/sub");
    yt.write(d + "/sub/lib.y", "def f(x: long) -> long {\n    let u = 1;\n    x\n};\nexport { f };\n");
    yt.write(d + "/main.y", "import lib from \"./sub/lib.y\";\ndef g() -> long {\n    let v = 2;\n    lib.f(3)\n};\nprintln(g());\n");
    let want = "sub/lib.y:2:5: warning: unused variable 'u'\n3:5: warning: unused variable 'v'\n";
    let c = yt.cmd([cc, "-o", "a.out", "main.y"]);
    c.cwd = d;
    c.timeout = 120 * yt.SCALE;
    let r = yt.run(c);
    let run = yc.run_bin(d + "/a.out", [], "", 10).out;
    yt.check("warnings on stderr, the build goes on (" + tag + ")", r.code == 0 && r.out == "" && r.err == want && run == "3\n",
        "exit=" + r.code as str + ", stdout '" + r.out + "', stderr '" + yt.clip(r.err, 300) + "', run '" + run + "'");
    let w = in_dir(d, [cc, "--warnings=none", "-o", "w.out", "main.y"], 120);
    yt.check("-w: no warnings, the same bytes (" + tag + ")", w.code == 0 && w.out == "" && yt.same_file(d + "/a.out", d + "/w.out"),
        "exit=" + w.code as str + ", output '" + yt.clip(w.out, 300) + "'");
    c.argv = [cc, "--emit=asm", "main.y"];
    let s = yt.run(c);
    yt.check("-S: the listing on stdout, warnings on stderr (" + tag + ")",
        s.code == 0 && s.out != "" && !s.out.contains("warning") && s.err == want,
        "exit=" + s.code as str + ", stderr '" + yt.clip(s.err, 300) + "'");
    fs.remove_all(d);
};

// A compiler found through PATH resolves its std units from /proc/self/exe, not
// from argv()[0] (then just "ycc"): a checkout reached by bare name and an
// installed copy with std/ beside it both find fs. From a neutral cwd, so
// nothing is picked up out of the source tree by accident.
def via_path(cc: str) {
    let tag = base(cc);
    let d = yt.tmp_dir("path");
    fs.make_dirs(d + "/work");
    yt.write(d + "/work/prog.y", "import fs;\nprintln(fs.exists(\"/\"));\n");
    let bindir = path.dirname(cc);
    let path = yt.env("PATH", "/usr/bin:/bin");
    def try_(name: str, dirs: str, what: str) {
        fs.remove_file(d + "/work/out");
        let c = yt.cmd([name, "prog.y", "-o", "out"]);
        c.cwd = d + "/work";
        c.merge = true;
        c.timeout = 120 * yt.SCALE;
        c.env = ["PATH=" + dirs + ":" + path];
        let r = yt.run(c);
        let run = yc.run_bin(d + "/work/out", [], "", 10).out;
        yt.check(what + " (" + tag + ")", r.code == 0 && r.out == "" && run == "true\n",
            "exit=" + r.code as str + ", output '" + yt.clip(r.out, 300) + "', run '" + run + "'");
    };
    // (a) the compiler's own directory on PATH: std/ is src/y/std beside it
    try_(tag, bindir, "std units found through PATH in a checkout");
    // (b) an installed copy with std/ (and arch/, for a pack-less cycc) beside it
    let inst = d + "/install";
    fs.make_dirs(inst);
    fs.copy(cc, inst + "/ycc-installed");
    fs.set_mode(inst + "/ycc-installed", 0o755);
    yt.sh("cp -r " + yt.q(yc.ROOT + "/src/y/std") + " " + yt.q(inst + "/std") + " && cp -r "
        + yt.q(yc.ROOT + "/src/y/rt") + " " + yt.q(inst + "/rt") + " && cp -r "
        + yt.q(yc.ROOT + "/src/y/kernel") + " " + yt.q(inst + "/kernel") + " && cp -r "
        + yt.q(yc.ROOT + "/src/y/arch") + " " + yt.q(inst + "/arch"));
    try_("ycc-installed", inst, "std units found through PATH beside the binary");
    // the checkout's directory behind it on PATH: the module beside it wins
    try_("ycc-installed", inst + ":" + bindir, "an installed copy prefers its own std");
    fs.remove_all(d);
};

// Driver failures: the same line from both copies, and exit 1.
def cli_error(name: str, want: str, args: [str]) {
    foreach (cc in yc.DRIVERS) {
        let c = yt.cmd([cc] + args);
        c.merge = true;
        c.timeout = 120 * yt.SCALE;
        let r = yt.run(c);
        let found = false;
        foreach (l in yt.lines(r.out)) {
            if (l == want) { found = true; };
        };
        yt.check("CLI error " + name + " (" + base(cc) + ")", r.code == 1 && found,
            "exit=" + r.code as str + ", expected '" + want + "', got: " + yt.clip(r.out, 300));
    };
};

def cli_errors() -> [[str]] {
    let t01 = yc.ROOT + "/test/y/native/t01_arith.y";
    let w = yt.scratch() + "/wlevel.out";
    let tg = yt.scratch() + "/target.out";
    [["optimization missing value", "ycc: --optimize needs a value", "--optimize"],
     ["optimization invalid value", "ycc: --optimize wants speed or size, got '2'", "--optimize=2"],
     ["optimization conflicting goals", "ycc: size and speed optimizations are mutually exclusive", "--optimize=size", "--optimize=speed"],
     ["optimization reversed goals", "ycc: size and speed optimizations are mutually exclusive", "--optimize=speed", "--optimize=size"],
     ["build optimization conflicting goals", "ycc: size and speed optimizations are mutually exclusive", "build", "--optimize=size", "--optimize=speed"],
     ["bad output kind", "ycc: --emit wants asm, source, wasm or wat, got 'bad'", "--emit=bad"],
     ["conflicting output kinds", "ycc: choose one output kind: asm, source, wasm or wat", "--emit=asm", "--emit=source"],
     ["run needs executable", "ycc: run needs executable output", "run", "--emit=asm"],
     ["bad warnings", "ycc: --warnings wants none, default, extra, heap, all or fix, got '3'", "--warnings=3"],
     ["-W needs a level", "ycc: -W needs LEVEL", "-W"],
     ["-W bad level", "ycc: --warnings wants none, default, extra, heap, all or fix, got '3'", "-W", "3"],
     ["bad std", "ycc: --std wants pack or source, got 'bad'", "--std=bad"],
     ["empty named output", "ycc: --output needs a path", "--output="],
     ["build refuses assembly", "ycc: build accepts executable build options only (see ycc --help)", "build", "--emit=asm"],
     ["unknown flag", "ycc: unknown flag '--bad' (see ycc -h)", "--bad"],
     ["-o with an empty path", "ycc: -o needs a path, got ''", "-o", "", t01],
     ["-o last, with no path", "ycc: -o needs an argument", t01, "-o"],
     ["--emit=exe was never a value", "ycc: --emit wants asm, source, wasm or wat, got 'exe'", "--emit=exe", "-o", w, t01],
     ["--one outside build", "ycc: --one is only for ycc build", "--one=x", t01],
     ["--arch without an arch", "ycc: --arch needs an arch (x64, aarch64)", "-o", tg, t01, "--arch"],
     // --target: both spellings; anything after --target is its name, so only
     // the flag LAST reaches "needs a name"
     ["--target without a name", "ycc: --target needs an OS (linux, win, kernel, web, macos)", "-o", tg, t01, "--target"],
     ["--target with an unknown name", "ycc: unknown target 'plan9' (linux, win, kernel, web, macos)", "--target=plan9", "-o", tg, t01],
     ["--target=windows is unknown", "ycc: unknown target 'windows' (linux, win, kernel, web, macos)", "--target=windows", "-o", tg, t01],
     ["--target=aarch64 is unknown", "ycc: unknown target 'aarch64' (linux, win, kernel, web, macos)", "--target=aarch64", "-o", tg, t01],
     ["--arch with an unknown name", "ycc: unknown arch 'x86' (x64, aarch64)", "--arch=x86", "-o", tg, t01],
     ["--arch conflicts", "ycc: conflicting --arch values (x64, aarch64)", "--arch=x64", "--arch=aarch64", "-o", tg, t01],
     ["--arch does not fit win", "ycc: --target=win is x64 only", "--target=win", "--arch=aarch64", "-o", tg, t01],
     ["--arch does not fit macos", "ycc: --target=macos is aarch64 only", "--target=macos", "--arch=x64", "-o", tg, t01],
     ["macos run needs Apple linker", "ycc: --target=macos writes a project; link and run it on a Mac", "run", "--target=macos", t01],
     ["debug on macos", "ycc: -g, --pack and --ob are not available for --target=macos", "--target=macos", "-g", "-o", tg, t01],
     ["pack on macos", "ycc: -g, --pack and --ob are not available for --target=macos", "--target=macos", "--pack", "-o", tg, t01],
     ["obfuscate on macos", "ycc: -g, --pack and --ob are not available for --target=macos", "--target=macos", "--ob", "-o", tg, t01],
     ["--arch does not fit web", "ycc: --target=web is wasm32 (--arch does not apply)", "--target=web", "--arch=x64", "-o", tg, t01],
     // the web target's own flags and refusals (S1); su_web runs the programs
     ["emit wat on linux", "ycc: --emit=wat is only for --target=web", "--emit=wat", "-o", tg, t01],
     ["emit wasm on linux", "ycc: --emit=wasm is only for --target=web", "--emit=wasm", "-o", tg, t01],
     ["web stack not a size", "ycc: --web: 'stack' wants a byte size from 64K to 256M (a K or M suffix is allowed), got 'big'", "--target=web", "--web=stack=big", "-o", tg, t01],
     ["web stack out of range", "ycc: --web: 'stack' wants a byte size from 64K to 256M (a K or M suffix is allowed), got '1K'", "--target=web", "--web=stack=1K", "-o", tg, t01],
     ["web key without =", "ycc: --web wants KEY=VALUE, got 'nope'", "--target=web", "--web=nope", "-o", tg, t01],
     ["pack on web", "ycc: --pack requires Linux ELF or Windows PE (--target=web writes a wasm module)", "--target=web", "--pack", "-o", tg, t01],
     ["obfuscate on web", "ycc: --ob is not available for --target=web", "--target=web", "--ob", "-o", tg, t01],
     ["target conflicts", "ycc: conflicting --target values (web, kernel)", "--target=web", "--target=kernel", "-o", tg, t01],
     ["page directory failure", "ycc: cannot make the page directory '/nonexistent/yweb'", "--target=web", "-o", "/nonexistent/yweb", yc.ROOT + "/test/web/w001_hello.y"],
     ["no input file", "error: no input file (see ycc -h)"],
     ["multiple input files", "error: ycc compiles one program; use imports to combine files", t01,
      yc.ROOT + "/test/y/native/t02_recursion.y"],
     ["cannot read input", "error: cannot read file '/no-such-cov-ycc-input.y'", "/no-such-cov-ycc-input.y"],
     // a directory opens for reading but read(2) refuses it; it once compiled
     // into an empty executable
     ["input is a directory", "error: cannot read file '" + yt.scratch() + "'", yt.scratch()],
     ["assembly write failure", "error: writing '/nonexistent/dir/out' failed", "--emit=asm", "-o", "/nonexistent/dir/out", t01],
     ["executable write failure", "error: writing '/nonexistent/dir/out' failed", "-o", "/nonexistent/dir/out", t01],
     // /dev/full takes the bytes and fails at the flush: the C twin buffers and
     // once ignored fclose's answer, exiting 0 with nothing written
     ["assembly write failure at the flush", "error: writing '/dev/full' failed", "--emit=asm", "-o", "/dev/full", t01],
     ["executable write failure at the flush", "error: writing '/dev/full' failed", "-o", "/dev/full", t01]]
};

// -o to a device: the bytes go out and there is no mode to set, so it succeeds.
def output_to_device() {
    let t01 = yc.ROOT + "/test/y/native/t01_arith.y";
    foreach (cc in yc.DRIVERS) {
        let c = yt.cmd([cc, "-o", "/dev/null", t01]);
        c.merge = true;
        c.timeout = 120 * yt.SCALE;
        let r = yt.run(c);
        yt.check("-o /dev/null (" + base(cc) + ")", r.code == 0, "exit=" + r.code as str + ": " + yt.clip(r.out, 300));
    };
};

// A chain of 33 nested imports is fatal (a cycle stops at `seen` first).
def import_depth() {
    let d = yt.tmp_dir("depth");
    for i in 0..32 {
        yt.write(d + "/d" + i as str + ".y", "import d" + (i + 1) as str + ";\n");
    };
    yt.write(d + "/d32.y", "");
    yt.write(d + "/main.y", "import d0;\nprintln(\"unreachable\");\n");
    cli_error("import depth", "error: native import depth exceeded (cycle?)", ["-o", d + "/a.out", d + "/main.y"]);
    let g = d + "/p.y";
    yt.write(g, "println(1);\n");
    cli_error("gc mode", "ycc: --gc wants never, auto, always, stress or poison, got 'bogus'", ["--gc=bogus", "-o", d + "/a.out", g]);
    fs.remove_all(d);
};

// Running out of memory looks the same from both copies: the same text, on the
// same stream, with the same status. 120 000 tiny functions need well over the
// 400 MB cap, which still leaves a dynamically linked cycc room to load.
def oom() {
    let d = yt.tmp_dir("oom");
    let src: [str] = [];
    for i in 0..120000 {
        src += "def f" + i as str + "(a: long) -> long { let s = 0; s += a; s * 2; }\n";
    };
    src += "println(f0(1));\n";
    yt.write(d + "/big.y", join(src, ""));
    let seen = 0;
    foreach (cc in yc.DRIVERS) {
        let c = yt.cmd([cc, "-o", d + "/big.bin", d + "/big.y"]);
        c.mem_kb = 409600;
        c.timeout = 120 * yt.SCALE;
        let r = yt.run(c);
        if (r.code == 1 && r.err == "runtime error: out of memory\n" && r.out == "") {
            seen += 1;
        } else {
            yt.fail("OOM report (" + base(cc) + ")", "exit=" + r.code as str + ", out='" + yt.clip(r.out, 200) + "', err='"
                + yt.clip(r.err, 200) + "'");
        };
    };
    if (seen == len(yc.DRIVERS)) { yt.pass("OOM reported on stderr with exit 1"); };
    fs.remove_all(d);
};

// 300 undefined variables answer with 300 lines, one each, in position order:
// the dedup is keyed by position, so a dropped or repeated one shows.
def many_errors(cc: str) {
    let d = yt.tmp_dir("many");
    let src: [str] = [];
    for i in 0..300 {
        src += "def f" + i as str + "() -> long { missing" + i as str + " }\n";
    };
    yt.write(d + "/many.y", join(src, ""));
    let r = yc.compile(cc, [], d + "/many.y", d + "/many.bin", 120);
    let ls = yt.lines(r.out);
    let n = 0;
    foreach (l in ls) {
        if (l.contains("undefined variable 'missing")) { n += 1; };
    };
    let first = if (ls.length > 0) { ls[0] } else { "" };
    let last = if (ls.length > 0) { ls[ls.length - 1] } else { "" };
    yt.check("300 errors, one per position (" + base(cc) + ")",
        r.code == 1 && n == 300 && first == "1:20: error: undefined variable 'missing0'"
        && last == "300:22: error: undefined variable 'missing299'",
        "exit=" + r.code as str + ", lines=" + n as str + ", first='" + first + "', last='" + last + "'");
    fs.remove_all(d);
};

// A fifo has no size to ask for, so the whole-file path cannot be used and the
// stream is read to its end; the C copy once said "cannot read file". One fifo
// per compiler, and the two assemblies must match.
def fifo_asm(cc: str, out: str) -> long {
    let d = yt.tmp_dir("fifo");
    let p = yt.cz(d + "/in.y");
    syscall(259, -100, &p[0], 4480, 0);
    let text = yt.read(yc.ROOT + "/test/y/native/t01_arith.y");
    let w = fork { fs.write_text(d + "/in.y", text); };
    let c = yt.cmd([cc, "--emit=asm", d + "/in.y", "-o", out]);
    c.timeout = 60 * yt.SCALE;
    let r = yt.run(c);
    wait_pid(w);
    fs.remove_all(d);
    r.code
};

def fifo() {
    let ok = 0;
    foreach (cc in yc.DRIVERS) {
        let ec = fifo_asm(cc, yt.scratch() + "/fifo_" + base(cc) + ".s");
        if (ec == 0) { ok += 1; } else { yt.fail("read a fifo (" + base(cc) + ")", "exit " + ec as str + " from --emit=asm on a fifo"); };
    };
    if (ok == 2 && yt.same_file(yt.scratch() + "/fifo_" + base(yc.YCC) + ".s", yt.scratch() + "/fifo_" + base(yc.CYCC) + ".s")) {
        yt.pass("fifo read identical from both copies");
    };
};

// `ycc --emit=source` dumps the source the lexer sees; re-compiling the dump gives the
// same binary, and a meta file's dump holds the GENERATED text.
def meta_dump(prog: str, tag: str) {
    let d = yt.tmp_dir("meta");
    let a = yc.compile(yc.YCC, [], prog, d + "/a", 120);
    if (a.code != 0) {
        yt.fail(tag + " compile", yt.clip(a.out, 200));
        return;
    };
    let c = yt.cmd([yc.YCC, "--emit=source", prog]);
    c.out = d + "/dump.y";
    c.timeout = 120 * yt.SCALE;
    let e = yt.run(c);
    if (e.code != 0) {
        yt.fail(tag + " --emit=source", "exit " + e.code as str);
        return;
    };
    let b = yc.compile(yc.YCC, [], d + "/dump.y", d + "/b", 120);
    if (b.code != 0) {
        yt.fail(tag + " recompile the dump", yt.clip(b.out, 200));
        return;
    };
    yt.check(tag + ": recompiling the --emit=source dump gives the same bytes", yt.same_file(d + "/a", d + "/b"),
        "the binary from the dump differs");
    fs.remove_all(d);
};

// --dump prints a stage and writes no executable. The stage names and the
// expected fragments are part of the driver's learning interface, so each one
// gets a check: a renamed binding, a type line, an IR mnemonic, and the token
// stream's eof.
def dump_stages() {
    let d = yt.tmp_dir("dump");
    yt.write(d + "/x.y", "let x = 1 + 2;\nprintln(x);\n");
    let rows: [[str]] = [
        ["tokens", "eof"],
        ["ast", "Binary \"+\""],
        ["renamed", "x$1"],
        ["types", "x$1 : long"],
        ["ir", "mov $1, %rax"],
        ["ir-opt", "# stage: machine IR"]];
    foreach (row in rows) {
        let c = yt.cmd([yc.YCC, "--dump=" + row[0], "x.y"]);
        c.cwd = d;
        c.merge = true;
        c.timeout = 120 * yt.SCALE;
        let r = yt.run(c);
        yt.check("--dump=" + row[0], r.code == 0 && r.out.contains(row[1]) && !fs.exists(d + "/a.out"),
            "exit=" + r.code as str + ", missing '" + row[1] + "', output: " + yt.clip(r.out, 300));
    };
    yt.write(d + "/life.y", "def make() -> str { chr(65) };\nregion { print(make()); };\n");
    let life = in_dir(d, [yc.YCC, "--dump=lifetime", "life.y"], 10);
    yt.check("--dump=lifetime reports a mapped call and its region", life.code == 0 &&
        life.out.contains("life.y:2:") && life.out.contains("the call to 'make': allocation [region]") &&
        !fs.exists(d + "/a.out"), yt.clip(life.out, 550));
    fs.remove_all(d);
};

type DumpCli = { name: str, want: str, args: [str] };

// A --dump run is a reader, not a build: the choices that would write or run
// something are refused by name instead of being silently ignored.
def dump_cli_errors() {
    let d = yt.tmp_dir("dump-cli");
    let t01 = yc.ROOT + "/test/y/native/t01_arith.y";
    let rows: [DumpCli] = [
        { name: "unknown stage", want: "ycc: --dump wants tokens, ast, renamed, types, owned, lifetime, ir or ir-opt, got 'nope'", args: ["--dump=nope", t01] },
        { name: "two stages", want: "ycc: choose one --dump stage, got 'ast' and 'tokens'", args: ["--dump=ast", "--dump=tokens", t01] },
        { name: "dump and emit", want: "ycc: choose --dump or --emit, not both", args: ["--dump=ast", "--emit=asm", t01] },
        { name: "dump and -o", want: "ycc: --dump writes to stdout; -o does not apply", args: ["--dump=ast", "-o", d + "/out", t01] },
        { name: "dump and run", want: "ycc: --dump writes no executable, so it cannot run one", args: ["--dump=ast", "run", t01] },
        { name: "dump and fix", want: "ycc: --dump and --warnings=fix do not combine (one reads, one edits)", args: ["--dump=ast", "--warnings=fix", t01] },
        { name: "dump and pack", want: "ycc: --dump writes no executable, so it cannot pack one", args: ["--dump=ast", "--pack", t01] },
        { name: "dump and obfuscate", want: "ycc: --dump shows the stages before obfuscation; it cannot combine with --ob", args: ["--dump=ast", "--ob", t01] }];
    foreach (row in rows) {
        let r = in_dir(d, [yc.YCC] + row.args, 120);
        yt.check("dump CLI error " + row.name, r.code == 1 && r.out.contains(row.want),
            "exit=" + r.code as str + ", expected '" + row.want + "', got: " + yt.clip(r.out, 300));
    };
    fs.remove_all(d);
};

// ── the build a meta generator sees (S15) ───────────────────────────────
// --emit=source renders the target fields and the command line reaches -D/-U,
// escaping survives both quotes, and a project's manifest defines lose to the
// command line in every child package.

def meta_targets() -> void {
    let f = yc.ROOT + "/test/meta/targets.y";
    let rows = [
        { flags: ["--target=linux"], t: "linux", os: "linux", arch: "x64" },
        { flags: ["--target=win"], t: "win", os: "windows", arch: "x64" },
        { flags: ["--target=linux", "--arch=aarch64"], t: "linux", os: "linux", arch: "aarch64" },
        { flags: ["--target=macos"], t: "macos", os: "macos", arch: "aarch64" },
        { flags: ["--target=kernel"], t: "kernel", os: "none", arch: "x64" },
        { flags: ["--target=web"], t: "web", os: "web", arch: "wasm32" }];
    foreach (r in rows) {
        let c = yt.cmd([yc.YCC, "--emit=source"] + r.flags + [f]);
        c.merge = true;
        c.timeout = 120 * yt.SCALE;
        let e = yt.run(c);
        let q = chr(34);
        let w1 = "const YCC_TARGET = " + q + r.t + q + ";";
        let w2 = "const YCC_OS = " + q + r.os + q + ";";
        let w3 = "const YCC_ARCH = " + q + r.arch + q + ";";
        yt.check("meta --emit=source " + r.t + " " + r.arch,
            e.code == 0 && e.out.contains(w1) && e.out.contains(w2) && e.out.contains(w3),
            "exit=" + e.code as str + ": " + yt.clip(e.out, 300));
    };
};

def meta_changed_import() -> void {
    let d = yt.tmp_dir("meta-change");
    defer fs.remove_all(d)
    yt.write(d + "/dep.y", "// # in a comment\nconst answer = 41;\n");
    yt.write(d + "/main.y", "import dep from \"./dep.y\";\n" +
        "#{ import fs; fs.write_text(\"dep.y\", \"const answer = 42;\\n\"); \"\" }#\n" +
        "let result = dep.answer;\n");
    let r = in_dir(d, [yc.YCC, "--emit=source", "main.y"], 60);
    yt.check("meta rechecks changed module text at the same file id",
        r.code == 0 && r.out.contains("const answer = 42;"), yt.clip(r.out, 300));
};

def meta_inputs() -> void {
    let d = yt.tmp_dir("minput");
    let f = yc.ROOT + "/test/meta/inputs.y";
    let val = "a" + chr(34) + "b" + chr(92) + "c" + chr(10) + "d é";
    let bin = d + "/in";
    let c = yc.compile(yc.YCC, ["-D", "TEXT=" + val, "-DDEFAULT", "--define", "EQ=a=b",
        "-D", "GONE", "-U", "GONE"], f, bin, 120);
    if (c.code != 0) {
        yt.fail("meta inputs compile", yt.clip(c.out, 300));
        fs.remove_all(d);
        return;
    };
    let want = val + chr(10) + "1" + chr(10) + "a=b" + chr(10) + "DEFAULT,EQ,TEXT" + chr(10)
        + "no" + chr(10);
    let r = yc.run_bin(bin, [], "", 10);
    yt.check("meta -D/-U/escaping", r.code == 0 && r.out == want,
        "got: " + yt.clip(r.out, 300));
    fs.remove_all(d);
};

// The new flags are the built compiler's: the C copy learns them when its seed
// is refreshed, so this check does not run both.
def meta_cli_errors() -> void {
    let t01 = yc.ROOT + "/test/y/native/t01_arith.y";
    let w = yt.scratch() + "/meta-cli.out";
    let cases = [
        ["-D bad name", "ycc: -D wants NAME or NAME=VALUE, got '1BAD'", "-D", "1BAD", "-o", w, t01],
        ["--define bad name", "ycc: -D wants NAME or NAME=VALUE, got 'A-B'", "--define", "A-B", "-o", w, t01],
        ["-U bad name", "ycc: -U wants NAME, got 'A=B'", "-U", "A=B", "-o", w, t01],
        ["-D without a name", "ycc: -D wants NAME or NAME=VALUE", "-o", w, t01, "-D"]];
    foreach (e in cases) {
        let c = yt.cmd([yc.YCC] + e[2:]);
        c.merge = true;
        c.timeout = 120 * yt.SCALE;
        let r = yt.run(c);
        let found = false;
        foreach (l in yt.lines(r.out)) {
            if (l == e[1]) { found = true; };
        };
        yt.check("meta CLI error " + e[0], r.code == 1 && found,
            "exit=" + r.code as str + ", expected '" + e[1] + "', got: " + yt.clip(r.out, 300));
    };
};

def meta_execution_limit() -> void {
    let d = yt.tmp_dir("meta-timeout");
    yt.write(d + "/timeout.y", "#{ sleep(30000); \"\" }#\n");
    let r = in_dir(d, [yc.YCC, "--emit=source", "timeout.y"], 12);
    yt.check("meta execution deadline", r.code == 1 && r.out.contains("the meta generator exceeded its 5-second execution limit"),
        "exit=" + r.code as str + " " + yt.clip(r.out, 300));
    fs.remove_all(d);
};

def explicit_std_import() -> void {
    let d = yt.tmp_dir("explicit-std");
    yt.write(d + "/fs.y", "def exists(name: str) -> bool { false };\n");
    yt.write(d + "/t.y", "import std.fs;\nprintln(fs.exists(\"t.y\"));\n");
    let r = in_dir(d, [yc.YCC, "run", "t.y"], 10);
    yt.check("import std.fs bypasses a local fs.y", r.code == 0 && r.out == "true\n", yt.clip(r.out, 300));
    yt.write(d + "/t.y", "import fs as local;\nimport { exists } from std.fs;\nprintln(local.exists(\"t.y\"));\nprintln(exists(\"t.y\"));\n");
    let mixed = in_dir(d, [yc.YCC, "run", "t.y"], 10);
    yt.check("aliased local and selected std modules coexist", mixed.code == 0 && mixed.out == "false\ntrue\n", yt.clip(mixed.out, 300));
    yt.write(d + "/t.y", "import std.unknown;\n");
    let bad = in_dir(d, [yc.YCC, "check", "t.y"], 10);
    yt.check("import std rejects an unknown module", bad.code == 1 &&
        bad.out.contains("unknown standard module 'unknown'"), yt.clip(bad.out, 300));
    fs.remove_all(d);
};

def json_diagnostics() -> void {
    let d = yt.tmp_dir("check-json");
    let misuse = "ycc: --diagnostics=json requires ycc check";
    foreach (args in [["--diagnostics=json", "t.y"], ["build", "--diagnostics=json"]]) {
        let bad = in_dir(d, [yc.YCC] + args, 10);
        yt.check("JSON diagnostics rejected for " + args[0], bad.code == 1 && bad.out.contains(misuse), yt.clip(bad.out, 500));
    };
    let plan = in_dir(d, [yc.YCC, "vendor", "--build-plan"], 10);
    yt.check("build plan rejected for vendor", plan.code == 1 &&
        plan.out.contains("error: --build-plan requires a full project build"), yt.clip(plan.out, 500));
    yt.write(d + "/h.y", "def good() -> long { 1 };\n");
    yt.write(d + "/t.y", "import h from \"./h.y\";\nlet n: long = \"wrong\";\nprintln(h.good() + n);\n");
    let r = in_dir(d, [yc.YCC, "check", "--diagnostics=json", "t.y"], 10);
    yt.check("JSON checker diagnostic maps through imports", r.code == 1 && r.out.starts_with("{\"code\":\"Y101\"") &&
        r.out.contains("\"file\":\"t.y\",\"line\":2,"), yt.clip(r.out, 500));
    yt.write(d + "/t.y", "/* unterminated\n");
    let syntax = in_dir(d, [yc.YCC, "check", "--diagnostics=json", "t.y"], 10);
    yt.check("JSON diagnostic for an unterminated comment", syntax.code == 1 &&
        syntax.out.contains("\"code\":\"Y100\"") && syntax.out.contains("unterminated block comment"), yt.clip(syntax.out, 500));
    yt.write(d + "/t.y", "import x from \"./missing.y\";\n");
    let missing = in_dir(d, [yc.YCC, "check", "--diagnostics=json", "t.y"], 10);
    yt.check("JSON diagnostic for a missing import", missing.code == 1 &&
        missing.out.contains("\"code\":\"Y106\"") && missing.out.contains("\"file\":\"t.y\",\"line\":1,"), yt.clip(missing.out, 500));
    fs.remove_all(d);
};

// The injected names may be called from a block, never defined. One case per
// family: the build record and const, and a helper.
def meta_reserved() -> void {
    let d = yt.tmp_dir("mres");
    let cases = [["def YCC(a: long) -> long { a };", "YCC"],
        ["type YccBuild = { a: long };", "YccBuild"],
        ["def ycc_quote(s: str) -> str { s };", "ycc_quote"]];
    foreach (e in cases) {
        yt.write(d + "/r.y", e[0] + chr(10) + "let x = #{ \"1\" }#;" + chr(10));
        let c = yc.compile(yc.YCC, [], d + "/r.y", d + "/r", 120);
        yt.check("meta reserved " + e[1],
            c.code == 1 && c.out.contains("'" + e[1] + "' is reserved: the meta pass injects it into the generator"),
            yt.clip(c.out, 240));
    };
    fs.remove_all(d);
};

def meta_line_count(s: str, want: str) -> long {
    let n = 0;
    foreach (l in s.split("\n")) {
        if (l.trim() == want) { n += 1; };
    };
    n
};

def meta_project() -> void {
    let d = yt.tmp_dir("mproj");
    yt.sh("cp -r " + yt.q(yc.ROOT + "/test/meta/app") + " " + yt.q(d + "/app"));
    let bin = d + "/app/build/app";
    let b1 = in_dir(d, [yc.YCC, "build", "app"], 240);
    let r1 = if (fs.is_file(bin)) { yc.run_bin(bin, [], "", 10).out } else { "" };
    yt.check("meta build: manifest defines", b1.code == 0 && r1 == "1" + chr(10) + "yes" + chr(10) + "1" + chr(10),
        "exit=" + b1.code as str + " got: " + yt.clip(b1.out + " / " + r1, 300));
    let args = [yc.YCC, "build", "app", "-D", "LEVEL=2", "-U", "GONE"];
    let b2 = in_dir(d, args, 240);
    let r2 = if (fs.is_file(bin)) { yc.run_bin(bin, [], "", 10).out } else { "" };
    yt.check("meta build: command line wins in every package", b2.code == 0 && r2 == "2" + chr(10) + "no" + chr(10) + "2" + chr(10),
        "exit=" + b2.code as str + " got: " + yt.clip(b2.out + " / " + r2, 300));
    // A child that did not read the -D would key its object differently and the
    // parent would compile the package a second time.
    yt.check("meta build: the children saw the defines",
        meta_line_count(b2.out, "compiling liba") == 1 && meta_line_count(b2.out, "compiling libb") == 1,
        yt.clip(b2.out, 300));
    let b3 = in_dir(d, [yc.YCC, "build", "app", "-D", "LEVEL=3", "-U", "GONE"], 240);
    yt.check("meta build: a define change rebuilds", b3.code == 0 && b3.out.contains("compiling libb"),
        yt.clip(b3.out, 300));
    // A [defines] key is the -D spelling.
    yt.sh("mkdir -p " + yt.q(d + "/bad"));
    yt.write(d + "/bad/y.toml", "[package]\nname = \"bad\"\n[defines]\nA-B = \"1\"\n");
    let eb = in_dir(d, [yc.YCC, "build", "bad"], 120);
    yt.check("meta build: a bad define name", eb.code == 1 && eb.out.contains("define name 'A-B' is not an identifier"),
        "exit=" + eb.code as str + ": " + yt.clip(eb.out, 300));
    fs.remove_all(d);
};

// ── target overlays ────────────────────────────────────────
// test/y/ycc/overlay holds one pair per behaviour; the suite copies it and
// compiles from inside the copy, so the messages name the same relative paths
// a user would see.
def overlays() -> void {
    let d = yt.tmp_dir("ovl");
    yt.sh("cp -r " + yt.q(yc.ROOT + "/test/y/ycc/overlay") + " " + yt.q(d + "/o"));
    let o = d + "/o";
    let c = in_dir(o, [yc.YCC, "--target=linux", "-o", "main", "main.y"], 120);
    let got = if (c.code == 0) { yc.run_bin(o + "/main", [], "", 10).out } else { "" };
    yt.check("overlay: replaces a def and a const, widens a record, appends a def and an export",
        c.code == 0 && got == "linux" + chr(10) + "keep" + chr(10) + "2" + chr(10) + "new" + chr(10),
        "exit=" + c.code as str + " got: " + yt.clip(c.out + " / " + got, 300));
    let w = in_dir(o, [yc.YCC, "--emit=source", "--target=win", "win.y"], 120);
    yt.check("overlay: only the current target's file is merged",
        w.code == 0 && w.out.contains("\"base\"") && !w.out.contains("\"linux\"") && !w.out.contains("\"new\""),
        yt.clip(w.out, 300));
    let e = in_dir(o, [yc.YCC, "--emit=source", "--target=linux", "main.y"], 120);
    yt.check("overlay: --emit=source keeps each file's own origins",
        e.code == 0 && e.out.contains("m.linux.y:3") && e.out.contains("m.y:4"),
        yt.clip(e.out, 400));
    // a root file that is itself the overlay
    let r = in_dir(o, [yc.YCC, "--target=linux", "-o", "root", "root.linux.y"], 120);
    let rg = if (r.code == 0) { yc.run_bin(o + "/root", [], "", 10).out } else { "" };
    yt.check("overlay: a root file can be the overlay", r.code == 0 && rg == "root-linux" + chr(10),
        "exit=" + r.code as str + " got: " + yt.clip(r.out + " / " + rg, 300));
    let sm = in_dir(o, [yc.YCC, "--target=linux", "-o", "semis", "semis.y"], 120);
    let so = if (sm.code == 0) { yc.run_bin(o + "/semis", [], "", 10).out } else { "" };
    yt.check("overlay: omitted separators and a braced return type preserve the following statements",
        sm.code == 0 && so == "42\n", "exit=" + sm.code as str + " got: " + yt.clip(sm.out + " / " + so, 300));
    // its own meta block, its own import, a new const
    let m = in_dir(o, [yc.YCC, "--target=linux", "-o", "meta", "meta_main.y"], 120);
    let mg = if (m.code == 0) { yc.run_bin(o + "/meta", [], "", 10).out } else { "" };
    yt.check("overlay: a meta block and imports work, and a new const is visible",
        m.code == 0 && mg == "linux" + chr(10) + "linux" + chr(10) + "7" + chr(10),
        "exit=" + m.code as str + " got: " + yt.clip(m.out + " / " + mg, 300));
    // a multi-line export statement gains the overlay's names, and the rest of
    // the statement is not parsed twice
    let x = in_dir(o, [yc.YCC, "--target=linux", "-o", "multi", "main2.y"], 120);
    let xg = if (x.code == 0) { yc.run_bin(o + "/multi", [], "", 10).out } else { "" };
    yt.check("overlay: a multi-line export statement gains the overlay's names",
        x.code == 0 && xg == "linux" + chr(10) + "6" + chr(10),
        "exit=" + x.code as str + " got: " + yt.clip(x.out + " / " + xg, 300));
    // every S14 diagnostic
    let cases = [
        ["signature", "e_sig.y", "overlay e_sig.linux.y:1: 'f' changes the signature of e_sig.y:1"],
        ["parameter", "e_param.y", "overlay e_param.linux.y:1: 'size' changes the signature of e_param.y:1"],
        ["field", "e_field.y", "overlay e_field.linux.y:1: type 'T' must keep every field of e_field.y's (it may add fields)"],
        ["union", "e_union.y", "overlay e_union.linux.y:1: a union type cannot be replaced"],
        ["statement", "e_stmt.y", "overlay e_stmt.linux.y:1: an overlay holds only declarations"],
        ["two on a line", "e_two.y", "overlay: e_two.y:1 declares more than one name on a line; split it to replace 'f'"],
        ["no base", "e_nobase.linux.y", "overlay e_nobase.linux.y has no base e_nobase.y"]];
    foreach (cs in cases) {
        let x = in_dir(o, [yc.YCC, "--target=linux", "-o", "e_" + cs[0], cs[1]], 60);
        yt.check("overlay error: " + cs[0], x.code == 1 && x.out.contains(cs[2]),
            "exit=" + x.code as str + ": " + yt.clip(x.out, 300));
    };
    // a diagnostic in replaced text points into the overlay file
    let b = in_dir(o, [yc.YCC, "--target=linux", "-o", "bad", "bad.y"], 60);
    yt.check("overlay: a diagnostic points into the overlay",
        b.code == 1 && b.out.contains("bad.linux.y:1:1: error:"), yt.clip(b.out, 300));
    // mutated overlays: a diagnostic or a build, never a crash or a hang
    let orig = yt.read(o + "/m.linux.y");
    let muts = [orig[:40], orig.replace("def f", "x f"), orig + "garbage\n", "",
        orig.replace("def g", "def g\ndef g"), orig.replace("const N", "const N = =")];
    let bad = "";
    let i = 0;
    while (i < len(muts)) {
        yt.write(o + "/m.linux.y", muts[i]);
        let x = in_dir(o, [yc.YCC, "--target=linux", "-o", "fz", "main.y"], 30);
        if (x.timed_out || !(x.code == 0 || x.code == 1)) {
            bad += " mutation " + i as str + ": exit " + x.code as str + " " + yt.clip(x.out, 120);
        };
        i++;
    };
    yt.write(o + "/m.linux.y", orig);
    yt.check("overlay: mutated overlays are a diagnostic or a build, never a crash", bad == "", bad);
    // A by-name module inside a package keeps its scope through the merge: the
    // overlay's file id must carry the module name (origin.mods), or the
    // base's globals read as undefined.
    let pb = in_dir(o + "/pkg", [yc.YCC, "build", "--target=linux"], 240);
    let pout = if (pb.code == 0) { yc.run_bin(o + "/pkg/build/p", [], "", 10).out } else { "" };
    yt.check("overlay: a package module keeps its scope through the merge",
        pb.code == 0 && pout == "2" + chr(10),
        "exit=" + pb.code as str + " got: " + yt.clip(pb.out + " / " + pout, 300));
    fs.remove_all(d);
};

// `ycc run FILE -- ARG...`: everything after `--` is the program's argv.
def run_args(cc: str) {
    let d = yt.tmp_dir("run");
    yt.write(d + "/p.y", "let a = argv();\nprintln(len(a) as str);\nlet i = 1;\nwhile (i < len(a)) { println(a[i]); i = i + 1; };\n");
    let r = in_dir(d, [cc, "run", "p.y", "--", "one", "two three"], 60);
    yt.check("run -- passes the program its argv (" + base(cc) + ")", r.out == "3\none\ntwo three\n", "got '" + yt.clip(r.out, 200) + "'");
    fs.remove_all(d);
};

// The program sees the environment `ycc run` was started with, and one started
// with none sees none.
def run_env(cc: str) {
    let d = yt.tmp_dir("run");
    yt.write(d + "/p.y", "import env;\nprintln(env.get(\"Y_RUN_ONE\") ?? \"none\");\nprintln(env.get(\"Y_RUN_TWO\") ?? \"none\");\n");
    let c = yt.cmd(["/usr/bin/env", "-i", "Y_RUN_ONE=a b=c", "Y_RUN_TWO=", cc, "run", d + "/p.y"]);
    let r = yt.run(c);
    yt.check("run passes the program its environment (" + base(cc) + ")", r.code == 0 && r.out == "a b=c\n\n", "got '" + yt.clip(r.out + r.err, 200) + "'");
    let bare = yt.run(yt.cmd(["/usr/bin/env", "-i", cc, "run", d + "/p.y"]));
    yt.check("run with an empty environment (" + base(cc) + ")", bare.code == 0 && bare.out == "none\nnone\n", "got '" + yt.clip(bare.out + bare.err, 200) + "'");
    fs.remove_all(d);
};

// heap_used() does not move with how argv[0] is spelled: one binary, three
// spellings, one number.
def heap_paths(cc: str) {
    let tag = base(cc);
    let d = yt.tmp_dir("heap");
    yt.write(d + "/p.y", "println(heap_used());\n");
    in_dir(d, [cc, "p.y", "-o", "p"], 60);
    if (!fs.is_file(d + "/p")) {
        yt.fail("heap_used -- does not move with argv[0] (" + tag + ")", "no binary");
        return;
    };
    let a = in_dir(d, ["./p"], 10).out;
    let b = in_dir(d, ["./p"], 10).out;
    let c = yc.run_bin(d + "/p", [], "", 10).out;
    let long_ = d + "/" + "x".repeat(90);
    fs.copy(d + "/p", long_);
    fs.set_mode(long_, 0o755);
    let l = yc.run_bin(long_, [], "", 10).out;
    yt.check("heap_used -- same number as ./, by absolute path and a 90-char name (" + tag + "): " + a.trim(),
        a == b && a == c && a == l, "./=" + a + " abs=" + c + " long=" + l);
    fs.remove_all(d);
};

// The source fixer is exposed by the Y driver. Run it on copies only: unsafe
// if-chain advice used to remove a side-effecting else, and same-line chains
// could revisit the first else until they exhausted the compiler's heap.
def lint_fix_safety() -> void {
    let d = yt.tmp_dir("lint-fix");
    let file = d + "/chain.y";
    let original = yt.read(yc.ROOT + "/test/y/native/t440_lint_chain_safety.y");
    yt.write(file, original);
    let before = yc.compile(yc.YCC, [], file, d + "/before", 120);
    let want = if (before.code == 0) { yc.run_bin(d + "/before", [], "", 10).out } else { "compile failed" };
    let fixed = in_dir(d, [yc.YCC, "--warnings=fix", file], 10);
    let text = yt.read(file);
    yt.check("--warnings=fix declines ambiguous same-line chains and retains side effects",
        fixed.code == 0 && text.contains("else { println(\"SIDE\"); }")
        && text.contains("if (n == 1) { false } else if (n == 2)")
        && text.contains("else if (n == 2) { true } else { false }"),
        "exit=" + fixed.code as str + ", output '" + yt.clip(fixed.out, 300) + "'");
    yt.check("--warnings=fix still applies safe ordered-range and multiline membership fixes",
        text != original && text.contains("n >= 1 && n <= 3") && text.contains("n in [1, 2]"),
        "safe fixes were not applied");
    let after = yc.compile(yc.YCC, [], file, d + "/after", 120);
    let got = if (after.code == 0) { yc.run_bin(d + "/after", [], "", 10).out } else { "compile failed" };
    yt.check("--warnings=fix preserves chain behavior", before.code == 0 && after.code == 0 && want == got && got.starts_with("SIDE\n"),
        "before '" + want + "', after '" + got + "', compile '" + yt.clip(after.out, 300) + "'");
    let again = in_dir(d, [yc.YCC, "--warnings=fix", file], 10);
    yt.check("--warnings=fix chain edits are idempotent", again.code == 0 && yt.read(file) == text,
        "exit=" + again.code as str + ", output '" + yt.clip(again.out, 300) + "'");
    foreach (stem in ["t438_lint_refactor_control", "t439_lint_refactor_folds"]) {
        let path = d + "/" + stem + ".y";
        let source = yt.read(yc.ROOT + "/test/y/native/" + stem + ".y");
        yt.write(path, source);
        let advice = in_dir(d, [yc.YCC, "--warnings=fix", path], 10);
        yt.check("new refactoring advice does not auto-edit " + stem,
            advice.code == 0 && yt.read(path) == source,
            "exit=" + advice.code as str + ", output '" + yt.clip(advice.out, 300) + "'");
    };
    fs.remove_all(d);
};


// Check generated code as well as the observable results in native fixtures.
def optimization_ir() -> void {
    let d = yt.tmp_dir("opt-ir");
    def listing(source: str) -> str {
        yt.write(d + "/x.y", source);
        let r = in_dir(d, [yc.YCC, "--gc=auto", "--dump=ir", "x.y"], 30);
        yt.check("compile optimization probe", r.code == 0 && r.out.contains("# function"), yt.clip(r.out, 400));
        r.out
    }
    let locals = listing("def local(x: long) { let r = { a: x, b: x + 1 }; let a = [r.a, r.b]; " +
        "let b: [byte; 3] = [1; 3]; a[0] + b[1] }");
    yt.check("local records and array storage fit in the frame", !locals.contains("call y_alloc"), locals);
    let closure = listing("def call(n: long) { let inc = (x: long) => x + n; inc(1) }");
    yt.check("only the shared capture cell needs allocation", closure.count("call y_alloc") == 1, closure);
    let reshape = listing("def make(xs: [long], n: long) noalloc -> Result<View[long; 2], ShapeError> { xs.view([-1, n]) }")
    yt.check("reshape returns both cases in caller storage", reshape.contains("call y_view_shape")
        && !reshape.contains("call y_alloc"), reshape)
    let tile = listing("def swap(w: WorkItem, xs: [i32]) compute -> void { let i = w.local_x(); " +
        "let tile = w.shared_i32(256); tile[i] = xs[i]; w.barrier(); xs[i] = tile[i ^ 1]; }\n" +
        "let k = gpu_kernel(swap, 256, 1, 1)")
    // The descriptor and function value are built in _start, not once per group.
    let entry = tile.split("# function _start")[0]
    yt.check("CPU group scratch and live lanes fit in its frame", entry.contains("$group")
        && !entry.contains("call y_alloc"), entry)
    let loop = listing("def scan(a: [long]) { for i in 0..len(a) { a[i] = a[i] + 1 } }");
    yt.check("same-array range load and store", !loop.contains("y_oob"), loop);
    let unsafe = listing("def scan(a: [long], b: [long]) { for i in 0..a.length { b[i] = a[i] } }");
    yt.check("unrelated receiver retains bounds check", unsafe.contains("y_oob"), unsafe);
    let written = listing("def scan(a: [long]) { for i in 0..a.length { i++; a[i] = 1 } }");
    yt.check("written index retains bounds check", written.contains("y_oob"), written);
    let fused = listing("def sum(xs: [long]) { xs.filter(x => x % 2 == 0).map(x => x*x).reduce((s,x) => s+x, 0) }");
    yt.check("scalar fold has no intermediate arrays, closure calls or bounds traps",
        !fused.contains("call y_alloc") && !fused.contains("y_arr_push") && !fused.contains("call *") && !fused.contains("y_oob"), fused);
    let array = listing("def copy(xs: [long]) { xs.filter(x => x > 0).map((x,i) => x+i) }");
    yt.check("only the final output is appended to", array.count("call y_arr_push") == 1, array);
    yt.write(d + "/append.y", "def row(xs: [f32], a: f32, b: f32, c: f32, d: f32) -> void { xs += [a, b, c, d] }")
    for goal in ["speed", "size"] {
        let p = in_dir(d, [yc.YCC, "--optimize=" + goal, "--dump=ir-opt", "append.y"], 30)
        let fast = p.out.split("    jmp ")[0]
        let direct = fast.contains("    ja ") && fast.count("    movl ") == 4 &&
            !fast.contains("call ") && fast.count("    push ") == 1
        yt.check("scalar append keeps growth fallback and selects register path (" + goal + ")",
            p.code == 0 && p.out.count("call y_arr_extend") == 1 && direct == (goal == "speed"), p.out)
    }
    // Inspect optimized IR, not merely the value left by the last store.
    yt.write(d + "/port.y", "type Port = packed { a: u8, _: byte, b: u16, c: u32, d: long }\n" +
        "def turn(base: long) noalloc -> long { let r = mmio(Port, base); " +
        "r.a = 1; r.b = 5; r.c = 6; r.d = 7; r.d = 7; " +
        "let x = r.d; let y = r.d; x + y + r.c + r.b + r.a }")
    for goal in ["speed", "size"] {
        let p = in_dir(d, [yc.YCC, "--optimize=" + goal, "--dump=ir-opt", "port.y"], 30)
        let ir = p.out
        // Packed accesses address fields directly, including their byte
        // displacements. Neither identical stores nor reads may disappear.
        yt.check("MMIO access widths and repetitions (" + goal + ")", p.code == 0 && !ir.contains("call y_alloc")
            && ir.count("mov %rax, 8(%rcx)") == 2 && ir.count("mov 8(%rax), %rax") == 2
            && ir.count("movb %al, (%rcx)") == 1 && ir.count("movw %ax, 2(%rcx)") == 1 && ir.count("movl %eax, 4(%rcx)") == 1
            && ir.count("movzbq (%rax), %rax") == 1 && ir.count("movzwq 2(%rax), %rax") == 1 && ir.count("movl 4(%rax), %eax") == 1, ir)
    }
    for flag in ["--no-raw", "--target=web", "--arch=aarch64"] {
        let p = in_dir(d, [yc.YCC, "check", flag, "port.y"], 30)
        let issue = flag == "--no-raw" ? "'mmio' is forbidden by --no-raw" : "MMIO requires a native x64 target"
        yt.check("MMIO rejected with " + flag, p.code != 0 && p.out.contains(issue), p.out)
    }
    fs.remove_all(d)
}

// The two goals preserve behavior, apply to packed and source std units, and
// produce identical code through the generated seed and the native compiler.
def optimization_modes() -> void {
    let d = yt.tmp_dir("optimize");
    let source = d + "/modes.y";
    yt.write(source, "import math;\n" +
        "def f(x: long) -> long { if (x < 0) { return -128; }; if (x == 0) { return 127; }; x * 9 };\n" +
        "def sum(n: long, s: long) -> long { if (n == 0) { s } else { self(n - 1, s + n) } };\n" +
        "foreach (x in [-1, 0, 3]) { println(f(x)); }; println(sum(100, 0));\n" +
        "println(math.sqrt(4.0)); println(argv().length);\n");
    foreach (mode in ["speed", "size"]) {
        let flags = ["--optimize=" + mode];
        let native = d + "/" + mode;
        let seed = native + ".seed";
        let a = yc.compile(yc.YCC, flags, source, native, 120);
        let b = yc.compile(yc.CYCC, flags, source, seed, 120);
        yt.check(mode + " generated seed/native byte parity", a.code == 0 && b.code == 0 && yt.same_file(native, seed),
            yt.clip(a.out + b.out, 500));
        let r = yc.run_bin(native, [], "", 10);
        yt.check(mode + " arithmetic, early returns, recursion and packed std", r.code == 0 && r.out == "-128\n127\n27\n5050\n2.000000\n1\n",
            "exit=" + r.code as str + ": " + yt.clip(r.out, 300));
        let disk = yc.compile(yc.YCC, flags + ["--std=source"], source, native + ".source", 120);
        yt.check(mode + " bundled/source std byte parity", disk.code == 0 && yt.same_file(native, native + ".source"), yt.clip(disk.out, 500));
        let run = in_dir(d, [yc.YCC, "run", "--optimize", mode, source, "--", "one"], 120);
        yt.check(mode + " run with program arguments", run.code == 0 && run.out == "-128\n127\n27\n5050\n2.000000\n2\n", yt.clip(run.out, 300));
    };
    let plain = yc.compile(yc.YCC, [], source, d + "/default", 120);
    yt.check("default optimization is speed", plain.code == 0 && yt.same_file(d + "/default", d + "/speed"), yt.clip(plain.out, 300));
    yt.check("size goal reduces executable bytes", yt.bytes_of(d + "/size").length < yt.bytes_of(d + "/speed").length, "size did not decrease");
    let branches = d + "/branches.y"
    yt.write(branches, "def unreachable() -> str { \"discarded-unreachable-text\" }\n" +
        "def label() -> str {\n" +
        "  if false { return unreachable() }\n" +
        "  if target.os == \"windows\" { return \"retained-in-pe-only\" }\n" +
        "  \"retained-in-elf-only\"\n}\nprintln(label())\n")
    for platform in ["linux", "win"] {
        let output = d + "/" + platform + ".bin"
        let built = yc.compile(yc.YCC, ["--target=" + platform, "-Osize"], branches, output, 120)
        let image = from_bytes(yt.bytes_of(output))
        yt.check(platform + " eliminates dead target and callee literals",
            built.code == 0 && !image.contains("discarded-unreachable-text") &&
            image.contains("retained-in-pe-only") == (platform == "win") &&
            image.contains("retained-in-elf-only") == (platform == "linux"), yt.clip(built.out, 300))
    }
    let legacy = yc.compile(yc.YCC, ["--emit=asm", "-g", "--warnings=none"], source, d + "/legacy.s", 120);
    let named = in_dir(d, [yc.YCC, "--emit", "asm", "--debug", "--warnings", "none", "--output", d + "/named.s", source], 120);
    yt.check("named options preserve legacy assembly/debug/warnings", legacy.code == 0 && named.code == 0 && yt.same_file(d + "/legacy.s", d + "/named.s"),
        yt.clip(legacy.out + named.out, 300));
    fs.remove_all(d);
};

def assertions(cc: str) -> void {
    let dir = yt.tmp_dir("assert");
    defer fs.remove_all(dir)
    let src = dir + "/main.y";
    let cmd = [cc, "run", "main.y"];
    yt.write(src, "def assert(n: long) -> void { println(n) }\n" +
        "def message() { println(\"unexpected\"); \"oops\" }\n" +
        "let i = 0\nassert i++ == 0, message()\nassert i == 1 || ++i == 2\n" +
        "assert !false\nassert (i == 1)\nassert [1].length == 1\nassert(i)\n");
    let good = in_dir(dir, cmd, 30);
    yt.check("assert evaluates once, short circuits and preserves tight calls (" + base(cc) + ")",
        good.code == 0 && good.out == "1\n", good.out);
    yt.write(src, "def exit(n: long) -> void { println(n) }\n" +
        "def eprintln(n: long) -> void { println(n) }\n" +
        "let n = 3\nassert n == 4, \"incorrect total\"\nprintln(\"continued\")\n");
    let bad = in_dir(dir, cmd, 30);
    yt.check("assert reports source and message and stops (" + base(cc) + ")",
        bad.code == 1 && bad.out.contains("main.y:4:1: assertion failed\n  assert n == 4\n  incorrect total\n")
        && !bad.out.contains("continued"), bad.out);
    let short = in_dir(dir, [cc, "run", "--strip-assert-source", "main.y"], 30);
    let full = in_dir(dir, cmd, 30);
    yt.check("strip assertion sites, not checks, messages or later cached builds (" + base(cc) + ")",
        short.code == 1 && short.out == "assertion failed\n  incorrect total\n"
        && full.code == 1 && full.out == bad.out, short.out + full.out);
    yt.write(src, "eprintln(\"main.y:2:1: assertion failed\\n  assert false\")\nassert false\n");
    let same = in_dir(dir, [cc, "run", "-Osize", "--strip-assert-source", "main.y"], 30);
    yt.check("stripping preserves user text identical to an assertion site (" + base(cc) + ")",
        same.code == 1 && same.out == "main.y:2:1: assertion failed\n  assert false\nassertion failed\n", same.out);
    yt.write(src, "assert false\n");
    let plain = in_dir(dir, cmd, 30);
    yt.check("assert without message (" + base(cc) + ")",
        plain.code == 1 && plain.out.contains("assertion failed\n  assert false\n"), plain.out);
    yt.write(src, "assert true, missing\n");
    let invalid = in_dir(dir, [cc, "check", "main.y"], 30);
    yt.check("assert message checked even on success (" + base(cc) + ")",
        invalid.code != 0 && invalid.out.contains("undefined variable 'missing'"), invalid.out)
}

def test_scopes_cli(cc: str) -> void {
    let d = yt.tmp_dir("scopes");
    defer fs.remove_all(d)
    let tag = " (" + base(cc) + ")";
    let app = d + "/app.y";
    yt.write(app, "def private_add(n: long) { n + 1 }\nprintln(\"APPLICATION\")\n" +
        "test arithmetic {\n    assert private_add(41) == 42\n}\n" +
        "test excluded {\n    import missing;\n    #{ println(\"GENERATOR\"); \"\" }#\n}\n");
    let plain = in_dir(d, [cc, "run", "app.y"], 30);
    yt.check("ordinary builds omit tests before imports and meta" + tag,
        plain.code == 0 && plain.out == "APPLICATION\n", plain.out);
    let inline = in_dir(d, [cc, "test", "--filter", "arithmetic", "app.y"], 60);
    yt.check("inline tests see private declarations but never run main" + tag,
        inline.code == 0 && !inline.out.contains("APPLICATION") && !inline.out.contains("GENERATOR"), inline.out);
    for header in ["test", "test/* label */named ", "test\nnamed_2\t", "; /* prefix */ test ", "; test "] {
        yt.write(app, "let latest = 1\n" + header + "{\n    import missing;\n}\nprintln(latest)\n");
        let compact = in_dir(d, [cc, "run", "app.y"], 30);
        yt.check("test scope header " + header.trim().replace("\n", " ") + tag, compact.code == 0 && compact.out == "1\n", compact.out);
    }
    yt.write(app, "test repeated {}\ntest repeated {}\n");
    let duplicate = in_dir(d, [cc, "test", "--list", "app.y"], 30);
    yt.check("duplicate siblings rejected" + tag, duplicate.code != 0 && duplicate.out.contains("duplicate test"), duplicate.out);
    yt.write(app, "def f() { test dynamic {} }\n");
    let invalid = in_dir(d, [cc, "check", "app.y"], 30);
    yt.check("no dynamic test declarations" + tag, invalid.code != 0 && invalid.out.contains("test scope"), invalid.out);
    fs.make_dirs(d + "/test/fixtures");
    fs.make_dirs(d + "/test/support");
    yt.write(d + "/test/fixtures/broken.y", "assert false\n");
    yt.write(d + "/test/support/helpers.y", "assert false\n");
    let file = d + "/test/state.y";
    yt.write(file, "#{ \"test generated {}\" }#\n");
    let generated = in_dir(d, [cc, "test", "test/state.y"], 60);
    yt.check("meta cannot register undiscovered cases" + tag,
        generated.code != 0 && generated.out.contains("expected a statically declared test scope, got 'test'"), generated.out);
    yt.write(file, "import std.test;\nlet n = 0\nprintln(\"SETUP\")\n" +
        "defer { println(\"TEARDOWN\") }\n" +
        "def helper() -> void {\n    defer { println(\"outer cleanup\") }\n" +
        "    defer { assert false, \"cleanup failed\"; println(\"UNREACHABLE\") }\n" +
        "    assert n++ == 2, \"helper failed\"\n    println(\"UNREACHABLE\")\n}\n" +
        "test group {\n    test broken { helper(); println(\"UNREACHABLE\") }\n" +
        "    test { assert n == 1; n++ }\n    assert n == 2\n}\n" +
        "test unavailable { test.skip(\"not here\") }\n" +
        "test parent { assert false; test blocked_case { println(\"UNREACHABLE\") } }\n");
    let listed = in_dir(d, [cc, "test", "--list", "test"], 30);
    yt.check("list never executes setup or helper trees" + tag, listed.code == 0 &&
        listed.out.contains("broken") && !listed.out.contains("SETUP") && !listed.out.contains("fixtures/") &&
        !listed.out.contains("support/"), listed.out);
    let run = in_dir(d, [cc, "test", "test"], 60);
    yt.check("failure crosses helpers, unwinds once, preserves siblings and cleanup errors" + tag,
        run.code != 0 && run.out.count("SETUP") == 1 && run.out.count("TEARDOWN") == 1 &&
        run.out.count("outer cleanup") == 1 && run.out.contains("helper failed") &&
        run.out.contains("cleanup failed") && run.out.contains("got 0") && !run.out.contains("UNREACHABLE") &&
        run.out.contains("1 passed") && run.out.contains("1 skipped") && run.out.contains("1 blocked"), run.out);
    yt.write(d + "/test/support/helpers.y",
        "export { check }\ndef check() -> void { defer { println(\"cleanup\") }; assert false, \"from helper\" }\n");
    yt.write(file, "import std.test;\nimport h from \"./support/helpers.y\";\n" +
        "let m = test.mock((n: long) => n + 1)\n" +
        "test a { assert m.f(1) == 2; assert m.calls_here() == [1]; h.check(); println(\"UNREACHABLE\") }\n" +
        "test b { assert m.calls == [1]; assert m.calls_here().length == 0 }\n");
    let mocked = in_dir(d, [cc, "test", "test"], 60);
    yt.check("implicit mock methods and imported assertion unwind" + tag,
        mocked.code != 0 && mocked.out.contains("from helper") && mocked.out.contains("cleanup")
        && mocked.out.contains("1 passed") && !mocked.out.contains("UNREACHABLE"), mocked.out);
    // Both modules contribute to a single meta generator. The two worker
    // runtime imports must remain local, including the helper's assertion.
    yt.write(d + "/test/support/helpers.y",
        "#{ \"def check_generated() -> void { assert 2 == 2 }\" }#\nexport { check_generated }\n");
    yt.write(d + "/test/support/value.y", "#{ \"let generated = 42\" }#\nexport { generated }\n");
    yt.write(file, "import h from \"./support/helpers.y\";\nimport v from \"./support/value.y\";\n" +
        "test generated_values { h.check_generated(); assert v.generated == 42 }\n");
    let meta_run = in_dir(d, [cc, "test", "test/state.y"], 60);
    yt.check("worker runtime stays out of shared meta generator" + tag,
        meta_run.code == 0 && meta_run.out.contains("2 assertions"), meta_run.out);
    let limited = yt.cmd([cc, "test", "test/state.y"]);
    limited.cwd = d;
    limited.merge = true;
    limited.env = ["YTEST_WORKER_MEM_KB=1"];
    let capped = yt.run(limited);
    yt.check("memory cap applies to worker, not compiler" + tag,
        capped.code != 0 && capped.out.contains("without completing") && !capped.out.contains("compile failed"), capped.out);
    yt.write(file, "type Point = value { x: long, y: long }\n" +
        "let a: Point = { x: 2, y: 5 }\nlet b = a\nb.x++\n" +
        "test same { let copy = a; assert copy == a }\ntest changed { assert b == a }\n");
    let compared = in_dir(d, [cc, "test", "test/state.y"], 60);
    yt.check("worker compares and reports copied value fields" + tag,
        compared.code != 0 && compared.out.contains("1 passed") && compared.out.contains("1 failed")
        && compared.out.contains("got {x: 3, y: 5}") && compared.out.contains("{x: 2, y: 5}"), compared.out);
    yt.write(file, "let a: float = -1\nlet b: f32 = -0.5\n" +
        "test same { assert a == -1; assert b == -0.5 }\n" +
        "test changed { assert a == -2 }\n");
    let signed = in_dir(d, [cc, "test", "test/state.y"], 60);
    yt.check("worker preserves signed numeric literal context" + tag,
        signed.code != 0 && signed.out.contains("1 passed") && signed.out.contains("1 failed")
        && signed.out.contains("expected -2"), signed.out);
    yt.write(file, "let n = 0\ntest ignored { n++ }\ntest selected { assert n == 0 }\nassert n == 0\n");
    let selected = in_dir(d, [cc, "test", "--filter=selected", "--json", "test"], 60);
    yt.check("filter retains parent but not siblings; JSON counts direct checks" + tag,
        selected.code == 0 && selected.out.contains("\"passed\":1") && selected.out.contains("\"assertions\":2")
        && !selected.out.contains("ignored"), selected.out);
    let empty = in_dir(d, [cc, "test", "--filter=absent", "test"], 30);
    yt.check("empty selection fails" + tag, empty.code != 0, empty.out);
    yt.write(file, "exit(0)\n");
    yt.write(d + "/test/z.y", "assert true\n");
    let crashed = in_dir(d, [cc, "test", "test"], 60);
    yt.check("exit without completion fails one file, next file runs" + tag,
        crashed.code != 0 && crashed.out.contains("1 passed"), crashed.out);
    fs.make_dirs(d + "/src");
    fs.remove_file(app);
    yt.write(d + "/src/lib.y", "def pick(n: long) { if n { 7 } else { 3 } }\n" +
        "def unused() { 0 }\n");
    yt.write(d + "/src/untested.y", "def missed() { 42 }\n");
    yt.write(file, "import lib from \"../src/lib.y\";\nassert lib.pick(1) == 7\n");
    yt.write(d + "/test/z.y", "import lib from \"../src/lib.y\";\nassert lib.pick(0) == 3\n");
    let report = in_dir(d, [cc, "test", "--coverage", "--json"], 90);
    yt.check("coverage merges worker hits and inventories untested modules" + tag,
        report.code == 0 && report.out.contains("\"coverage\":") && report.out.contains("src/untested.y")
        && report.out.contains("src/lib.y") && report.out.contains("\"passed\":2")
        && report.out.contains("\"functions_total\":3") && report.out.contains("\"functions_covered\":1")
        && report.out.contains("\"branches_covered\":2"), report.out);
    yt.write(d + "/src/lib.y", "def maybe(n: long) -> Result<long, str> {\n" +
        "    if n == 0 { fail \"zero\" }\n    n\n}\n" +
        "def via(n: long) -> Result<long, str> { try maybe(n) }\n" +
        "def pick(n: long) -> long {\n    let a = try via(n) catch { _ => 0 }\n" +
        "    let b: long? = n == 0 ? none : some(a)\n    let v = b ?? 3\n" +
        "    if n != 0 && v > 0 { return 7 }\n    v\n}\n");
    let edges = in_dir(d, [cc, "test", "--coverage", "--json"], 90);
    yt.check("coverage observes both Result, fallback and short-circuit paths" + tag,
        edges.code == 0 && edges.out.contains("\"branches_total\":14")
        && edges.out.contains("\"branches_covered\":14"), edges.out)
}

def check_command(cc: str) -> void {
    let dir = yt.tmp_dir("check");
    yt.write(dir + "/main.y", "import fs;\nimport io;\nlet data = (if let { value: _v } = (fs.read_text(\"x\")) { some(_v) } else { none });\nprintln(data == none);\n");
    let good = in_dir(dir, [cc, "check", "main.y"], 15);
    yt.check("check succeeds without writing an executable (" + base(cc) + ")",
        good.code == 0 && !fs.exists(dir + "/a.out"), good.out);
    let conflict = in_dir(dir, [cc, "check", "-o", "result", "main.y"], 15);
    yt.check("check refuses an output path (" + base(cc) + ")", conflict.code != 0 &&
        conflict.out.contains("check accepts source checking options only (see ycc --help)"), conflict.out);
    yt.write(dir + "/main.y", "println(missing);\n");
    let bad = in_dir(dir, [cc, "check", "main.y"], 15);
    let compile = in_dir(dir, [cc, "main.y"], 15);
    yt.check("check and compile report the same type errors (" + base(cc) + ")",
        bad.code != 0 && bad.code == compile.code && bad.out == compile.out, bad.out);
    yt.write(dir + "/main.y", "import gen from \"./gen.y\";\n");
    yt.write(dir + "/gen.y", "#{ print(\"meta ran\"); \"\" }#\n");
    let disabled = in_dir(dir, [cc, "check", "--no-meta", "main.y"], 15);
    yt.check("no-meta rejects imported generators before execution (" + base(cc) + ")",
        disabled.code != 0 && disabled.out.contains("meta blocks are disabled by --no-meta") &&
        !disabled.out.contains("meta ran"), disabled.out);
    yt.write(dir + "/main.y", "let x = 1;\nlet p = &x;\nprintln(*p);\nsyscall(39);\n");
    let raw = in_dir(dir, [cc, "check", "--no-raw", "main.y"], 15);
    yt.check("no-raw identifies pointer access and syscalls (" + base(cc) + ")",
        raw.code != 0 && raw.out.contains("raw pointer access is forbidden by --no-raw") &&
        raw.out.contains("'syscall' is forbidden by --no-raw"), raw.out);
    fs.remove_all(dir);
};

def hosted_config() -> void {
    let dir = yt.tmp_dir("hosted-config");
    let source = yc.ROOT + "/examples/toolkit-cli";
    yt.sh("cp -r " + yt.q(source) + " " + yt.q(dir + "/app"));
    let cmd = yt.raw_cmd([yc.YCC, "build", dir + "/app"]);
    cmd.timeout = 30 * yt.SCALE;
    cmd.merge = true;
    let build = yt.run(cmd);
    let bin = dir + "/app/build/read-config";
    yt.check("hosted template builds the configuration reader", build.code == 0 && fs.is_file(bin), yt.clip(build.out, 500));
    if (build.code == 0 && fs.is_file(bin)) {
        let output_failure = yt.raw_cmd([dir + "/app/build/toolkit", "json", dir + "/app/data/config.json"]);
        output_failure.out = "/dev/full";
        let blocked = yt.run(output_failure);
        yt.check("toolkit reports a failed stdout write", blocked.code == 1 && blocked.err.contains("cannot write stdout"),
            "exit=" + blocked.code as str + " " + blocked.err);
        let good = yt.run(yt.raw_cmd([bin, dir + "/app/data/config.json"]));
        yt.check("configuration reader prints the validated field", good.code == 0 && good.out == "Ada\n" && good.err == "", good.out + good.err);
        let input = dir + "/config.json";
        let missing = yt.run(yt.raw_cmd([bin, input]));
        yt.check("configuration reader sends file errors to stderr", missing.code == 1 && missing.out == "" &&
            missing.err.contains("cannot open"), missing.out + missing.err);
        foreach (example in [["{", "invalid JSON at byte"], ["{\"name\":true}", "$.name must be a string"],
            [" ".repeat(1048577), "input exceeds 1048576 bytes"]]) {
            yt.write(input, example[0]);
            let bad = yt.run(yt.raw_cmd([bin, input]));
            yt.check("configuration reader reports " + example[1], bad.code == 1 && bad.out == "" &&
                bad.err.contains(example[1]), bad.out + bad.err);
        };
    };
    fs.remove_all(dir);
};

def paint_example() -> void {
    let dir = yt.tmp_dir("paint");
    foreach (file in ["paint.y", "y.toml"]) {
        fs.copy(yc.ROOT + "/examples/paint/" + file, dir + "/" + file);
    };
    let cmd = yt.raw_cmd([yc.YCC, "build", "--no-raw", dir]);
    cmd.merge = true;
    let build = yt.run(cmd);
    let bin = dir + "/build/paint";
    if (yt.check("Paint builds without raw access", build.code == 0 && fs.is_file(bin), yt.clip(build.out, 500))) {
        let output = dir + "/demo.png";
        let run = yc.run_bin(bin, ["--check", "--out", output], "", 15 * yt.SCALE);
        if (yt.check("Paint displays and saves both original scenes",
            run.code == 0 && fs.is_file(dir + "/demo-tools.png"), yt.clip(run.out, 800))) {
            // Change only alpha. Dimensions, every RGB pixel and colour coverage
            // still agree, so a verifier based on colour counts would accept it.
            let demo = (if let { value: _v } = img.load(output) { some(_v) } else { none });
            if (yt.check("Paint demo PNG decodes", demo != none, output)) {
                let im = demo!;
                img.set_pixel(im, 0, 0, img.pixel(im, 0, 0) ^ (1 << 24));
                let changed = dir + "/changed.png";
                if (yt.check("write changed PNG", img.save(changed, im) is Ok<void>, changed)) {
                    let bad = yc.run_bin(bin, ["--verify", changed], "", 10 * yt.SCALE);
                    yt.check("Paint detects one changed alpha byte", bad.code == 1 &&
                        bad.out.contains("decoded demo matches original RGBA pixels"), yt.clip(bad.out, 800));
                };
            };
        };
    };
    fs.remove_all(dir);
};

def deep_chain() -> void {
    let dir = yt.tmp_dir("chain");
    let lines = ["def f0(x:long)->long { x }"];
    for i in 1..8000 {
        lines += "def f" + i as str + "(x:long)->long { f" + (i-1) as str + "(x) }"
    }
    for order in ["callee", "caller"] {
        let file = dir + "/chain.y";
        yt.write(file, join(lines, "\n") + "\nprintln(f7999(1))\n");
        let c = yt.raw_cmd(["sh", "-c", "ulimit -s 8192 && exec " + yt.q(yc.YCC) + " check " + yt.q(file)]);
        c.merge = true;
        let r = yt.run(c);
        yt.check("8 MiB stack " + order + " first", r.code == 0, yt.clip(r.out, 400));
        let rev: [str] = [];
        for i in 0..len(lines) { rev += lines[len(lines) - 1 - i] }
        lines = rev
    }
    fs.remove_all(dir)
}

def version_and_upgrade_cli() -> void {
    let v1 = yt.run(yt.raw_cmd([yc.YCC, "--version"]));
    yt.check("--version prints ycc version", v1.code == 0 && v1.out.starts_with("ycc ") && v1.out.ends_with("\n") && len(v1.out) > 5,
        "exit=" + v1.code as str + " out=" + v1.out + v1.err);
    let v2 = yt.run(yt.raw_cmd([yc.YCC, "-V"]));
    yt.check("-V matches --version", v2.code == 0 && v2.out == v1.out,
        "exit=" + v2.code as str + " out=" + v2.out + v2.err);
    let h = yt.run(yt.raw_cmd([yc.YCC, "upgrade", "-h"]));
    yt.check("upgrade -h prints usage", h.code == 0 && h.out.contains("Usage: ycc upgrade") && h.out.contains("--tag=TAG"),
        "exit=" + h.code as str + " out=" + h.out + h.err);
    let unk = yt.run(yt.raw_cmd([yc.YCC, "upgrade", "--bogus"]));
    yt.check("upgrade rejects unknown flag", unk.code != 0 && unk.err.contains("unknown option '--bogus'"),
        "exit=" + unk.code as str + " err=" + unk.err);
    let miss = yt.run(yt.raw_cmd([yc.YCC, "upgrade", "--tag"]));
    yt.check("upgrade rejects missing --tag value", miss.code != 0 && miss.err.contains("--tag needs a release tag"),
        "exit=" + miss.code as str + " err=" + miss.err);
    let bad = yt.run(yt.raw_cmd([yc.YCC, "upgrade", "--tag=../evil"]));
    yt.check("upgrade rejects invalid tag", bad.code != 0 && bad.err.contains("invalid release tag"),
        "exit=" + bad.code as str + " err=" + bad.err);
    let dir = yt.tmp_dir("upgrade-helpers");
    let src = dir + "/test_up.y";
    let bin = dir + "/test_up";
    yt.write(src,
        "import up from \"" + yc.ROOT + "/src/y/upgrade.y\";\n" +
        "def assert_eq(name: str, got: str, want: str) -> void {\n" +
        "    if (got != want) { eprint(name + \": got '\" + got + \"', want '\" + want + \"'\\n\"); exit(1); };\n" +
        "};\n" +
        "def assert_bool(name: str, got: bool, want: bool) -> void {\n" +
        "    if (got != want) { eprint(name + \": got \" + (got as str) + \", want \" + (want as str) + \"\\n\"); exit(1); };\n" +
        "};\n" +
        "def main() -> long {\n" +
        "    assert_eq(\"linux-x64\", up.asset_name(\"linux\", \"x64\"), \"ycc\");\n" +
        "    assert_eq(\"linux-a64\", up.asset_name(\"linux\", \"aarch64\"), \"ycc-aarch64\");\n" +
        "    assert_eq(\"win-x64\", up.asset_name(\"win\", \"x64\"), \"ycc.exe\");\n" +
        "    assert_eq(\"unknown\", up.asset_name(\"darwin\", \"x64\"), \"\");\n" +
        "    assert_bool(\"tag-ok\", up.valid_tag(\"v0.1.11\"), true);\n" +
        "    assert_bool(\"tag-bad-slash\", up.valid_tag(\"v0.1/11\"), false);\n" +
        "    assert_bool(\"tag-bad-dotdot\", up.valid_tag(\"v0..1\"), false);\n" +
        "    assert_bool(\"tag-bad-empty\", up.valid_tag(\"\"), false);\n" +
        "    assert_eq(\"redir-full\", up.parse_redirect_tag(\"https://github.com/octo-kumo/ycc/releases/tag/v0.1.11\"), \"v0.1.11\");\n" +
        "    assert_eq(\"redir-rel\", up.parse_redirect_tag(\"/octo-kumo/ycc/releases/tag/v0.2.0?foo=1#bar\"), \"v0.2.0\");\n" +
        "    assert_eq(\"redir-bad\", up.parse_redirect_tag(\"https://github.com/octo-kumo/ycc/releases\"), \"\");\n" +
        "    let sum = \"0123456789abcdef0123456789ABCDEF0123456789abcdef0123456789abcdef\";\n" +
        "    let sums = sum + \"  ycc\\n\" + sum + \" *ycc.exe\\r\\n\";\n" +
        "    assert_eq(\"sum-ycc\", up.parse_sha256sums(sums, \"ycc\"), sum.lower());\n" +
        "    assert_eq(\"sum-exe\", up.parse_sha256sums(sums, \"ycc.exe\"), sum.lower());\n" +
        "    assert_eq(\"sum-miss\", up.parse_sha256sums(sums, \"ycc-aarch64\"), \"\");\n" +
        "    let elf: [byte] = [0; 64]; elf[0] = 127; elf[1] = 69; elf[2] = 76; elf[3] = 70;\n" +
        "    let pe: [byte] = [0; 64]; pe[0] = 77; pe[1] = 90;\n" +
        "    assert_bool(\"magic-elf\", up.valid_binary_magic(elf, false), true);\n" +
        "    assert_bool(\"magic-elf-as-pe\", up.valid_binary_magic(elf, true), false);\n" +
        "    assert_bool(\"magic-pe\", up.valid_binary_magic(pe, true), true);\n" +
        "    assert_bool(\"magic-short\", up.valid_binary_magic([77, 90], true), false);\n" +
        "    assert_eq(\"sibling\", up.sibling_path(\"/tmp/ycc\", \".old\"), \"/tmp/ycc.old\");\n" +
        "    0\n" +
        "};\n" +
        "region { exit(main()); }\n");
    let comp = yc.compile(yc.YCC, ["--gc=never"], src, bin, 60);
    if (yt.check("upgrade helpers compile with --gc=never", comp.code == 0, yt.clip(comp.out, 500))) {
        let run = yc.run_bin(bin, [], "", 10);
        yt.check("upgrade helpers unit checks", run.code == 0, yt.clip(run.out, 500));
    };
    fs.remove_all(dir);
};

// ── diagnostic presentation ──────────────────────────────────────────────
// Redirected diagnostics stay the legacy one-line shape; a terminal gets the
// compact frame (header, source, caret+message), context adds lines, rich adds
// help, and preferences control colour, highlighting, grouping and links.

def diag_run(cc: str, d: str, args: [str], env: [str], via_tty: bool) -> yt.Res {
    let cmd: [str] = [cc] + args;
    if (via_tty) {
        let script = yt.which("script", "/usr/bin:/bin:/usr/local/bin");
        if (script == "") { return { code: -1, out: "(script not available)", err: "", timed_out: false, ms: 0, us: 0 }; };
        let words: [str] = [];
        foreach (a in cmd) { words += yt.q(a); };
        cmd = [script, "-qefc", join(words, " "), "/dev/null"];
    };
    let c = yt.cmd(cmd);
    c.cwd = d;
    c.merge = true;
    c.timeout = 30 * yt.SCALE;
    if (len(env) > 0) { c.env = env; };
    let r = yt.run(c);
    { code: r.code, out: r.out.replace("\r\n", "\n"), err: r.err, timed_out: r.timed_out, ms: r.ms, us: r.us }
};

def test_progress_cli() -> void {
    let cc = yc.YCC;
    let d = yt.tmp_dir("progress");
    defer { fs.remove_all(d); }
    let config = "XDG_CONFIG_HOME=" + d + "/cfg";
    let env = [config, "NO_COLOR=1"];
    let color = [config, "NO_COLOR="];
    yt.write(d + "/cases.y", "test suite {\n test first { assert true }\n test bad { assert false }\n test slow { sleep(250) }\n test last { assert true }\n}\n");
    let set_mode = diag_run(cc, d, ["config", "set", "output.test_progress", "rolling"], env, false);
    let run = ["test", "cases.y"];
    let rolling = diag_run(cc, d, run, env, true);
    yt.check("rolling preference keeps history, failures, running and upcoming cases",
        set_mode.code == 0 && rolling.code == 1 && rolling.out.split("PASS  cases.y › suite › first").length == 2
        && rolling.out.contains("FAIL  cases.y › suite › bad\nRUN   cases.y › suite › slow\nNEXT  cases.y › suite › last")
        && rolling.out.contains("3 passed · 1 failed"), yt.clip(rolling.out, 1200));
    let simple = diag_run(cc, d, run + ["--progress=simple"], env, true);
    yt.check("simple override counts leaves during a worker", simple.code == 1 && simple.out.contains("⠋ 0/4")
        && simple.out.contains(" 2/4") && !simple.out.contains("NEXT  "), yt.clip(simple.out, 500));
    for args in [["--progress", "summary"], ["--json"], ["--list"]] {
        let plain = diag_run(cc, d, run + args, env, true);
        yt.check("no progress with " + join(args, " "), plain.code == (args[0] == "--list" ? 0 : 1)
            && !plain.out.contains("\x1b") && !plain.out.contains("RUN   "), yt.clip(plain.out, 400));
    }
    let summary = run + ["--progress=summary"];
    let rich = diag_run(cc, d, summary, color, true);
    yt.check("colored failures and compact two-line terminal summary", rich.code == 1
        && rich.out.contains("\x1b[1;31mFAIL\x1b[0m  cases.y › suite › bad\n      cases.y:")
        && rich.out.contains("\x1b[1;32m3 passed\x1b[0m · \x1b[1;31m1 failed\x1b[0m\n      \x1b[2m1 file · ")
        && !rich.out.contains("RUN   "), yt.clip(rich.out, 500));
    let success = summary + ["--filter=first"];
    let forced = diag_run(cc, d, success + ["--color=always"], color, false);
    yt.check("force color on a successful test", forced.code == 0 && forced.out.contains("\x1b[1;32mPASS\x1b[0m")
        && forced.out.contains("1 assertion · "), forced.out);
    let disabled = diag_run(cc, d, success + ["--color=always"], env, true);
    yt.check("NO_COLOR wins over forced test color", disabled.code == 0 && !disabled.out.contains("\x1b"), disabled.out);
    let never = diag_run(cc, d, success + ["--color=never"], color, true);
    yt.check("color off preserves test layout", never.code == 0 && never.out.starts_with("PASS  1 passed\n      1 file")
        && !never.out.contains("\x1b"), never.out);
    for flag in ["--json", "--list"] {
        let raw = diag_run(cc, d, success + ["--color=always", flag], color, true);
        yt.check("machine output ignores forced color " + flag, raw.code == 0 && !raw.out.contains("\x1b"), raw.out);
    }
    let redirected = diag_run(cc, d, run + ["--progress=rolling"], color, false);
    yt.check("no terminal controls in redirected test results", redirected.code == 1
        && !redirected.out.contains("\x1b") && !redirected.out.contains("PASS  "), yt.clip(redirected.out, 400));
    let invalid_color = diag_run(cc, d, ["test", "--color=bad"], env, false);
    yt.check("invalid test color", invalid_color.code != 0 && invalid_color.out.contains("--color wants auto, always or never"), invalid_color.out);
    let invalid = diag_run(cc, d, ["test", "--progress=bad"], env, false);
    yt.check("invalid test progress", invalid.code != 0 && invalid.out.contains("--progress wants summary, rolling, simple"), invalid.out);
}

def diag_presentation(cc: str) -> void {
    let tag = base(cc);
    let d = yt.tmp_dir("diag");
    let cfg = d + "/cfg";
    fs.make_dirs(cfg + "/ycc");
    yt.write(d + "/t.y", "def calc() -> long {\n    let total: long = 1;\n    println(missing + other);\n    total\n};\nprintln(calc());\n");
    yt.write(d + "/kw.y", "def f() -> long {\n    let value: long = \"wrong\";\n    value\n};\n");
    let plain = ["XDG_CONFIG_HOME=" + cfg, "NO_COLOR=1"];
    let clean = ["XDG_CONFIG_HOME=" + cfg, "NO_COLOR="];
    let legacy = diag_run(cc, d, ["check", "t.y"], plain, false);
    let legacy_want = "3:13: error: undefined variable 'missing'\n3:23: error: undefined variable 'other'\n";
    yt.check("redirected diagnostics stay one-line (" + tag + ")",
        legacy.code == 1 && legacy.out == legacy_want, yt.clip(legacy.out, 300));
    let compact = diag_run(cc, d, ["check", "--diagnostics=compact", "--color=always", "kw.y"], clean, false);
    yt.check("compact frame is header, highlighted source, caret and message (" + tag + ")",
        compact.code == 1 && compact.out.contains("\x1b[1;31merror[Y101]")
        && compact.out.contains("\x1b[35mlet") && compact.out.contains("^^^\x1b[0m let 'value': expected long, got str")
        && yt.lines(compact.out).length == 3 && !compact.out.contains("= help:"), yt.clip(compact.out, 400));
    let context = diag_run(cc, d, ["check", "--diagnostics=context", "t.y"], plain, false);
    yt.check("context frame adds surrounding lines and groups nearby (" + tag + ")",
        context.code == 1 && context.out.contains("error[Y101] t.y:3:13")
        && context.out.contains("error[Y101] t.y:3:23")
        && context.out.contains("let total: long = 1;") && context.out.contains("4 │ ")
        && context.out.contains("^^^^^^^ undefined variable 'missing'")
        && context.out.contains("^^^^^ undefined variable 'other'")
        && context.out.split("println(missing + other);").length == 2
        && !context.out.contains("\x1b"), yt.clip(context.out, 500));
    let rich = diag_run(cc, d, ["check", "--diagnostics=rich", "--color=always", "t.y"], clean, false);
    yt.check("rich frame adds deduplicated help, no code note (" + tag + ")",
        rich.code == 1 && rich.out.contains("\x1b[1;31merror[Y101]")
        && rich.out.contains("\x1b[35mlet") && rich.out.contains("= help:")
        && rich.out.split("= help:").length == 2 && !rich.out.contains("= note:"), yt.clip(rich.out, 500));
    yt.write(cfg + "/ycc/config.toml", "[diagnostics]\nformat = \"rich\"\ncolor = \"always\"\nlinks = \"always\"\neditor = \"vscode\"\nhighlight = \"false\"\n");
    let vscode = diag_run(cc, d, ["check", "kw.y"], clean, true);
    yt.check("TTY preferences: vscode links, rich help, no highlight (" + tag + ")",
        vscode.code == 1 && vscode.out.contains("\x1b]8;;vscode://file")
        && vscode.out.contains("kw.y:2:5") && vscode.out.contains("\x1b[1;31m")
        && !vscode.out.contains("\x1b[35mlet") && vscode.out.contains("= help:"), yt.clip(vscode.out, 500));
    yt.write(cfg + "/ycc/config.toml", "");
    let tty = diag_run(cc, d, ["check", "kw.y"], clean, true);
    yt.check("TTY default is compact with color, highlight and file link (" + tag + ")",
        tty.code == 1 && tty.out.contains("error[Y101]") && tty.out.contains("kw.y:2:5")
        && tty.out.contains("\x1b]8;;file://") && tty.out.contains("\x1b[35mlet")
        && tty.out.contains("let 'value': expected long, got str")
        && yt.lines(tty.out).length == 3, yt.clip(tty.out, 500));
    let nocolor = diag_run(cc, d, ["check", "kw.y"], plain, true);
    yt.check("NO_COLOR keeps the frame and drops colour and links (" + tag + ")",
        nocolor.code == 1 && !nocolor.out.contains("\x1b")
        && nocolor.out.contains("error[Y101] kw.y:2:5")
        && nocolor.out.contains("let 'value': expected long, got str")
        && yt.lines(nocolor.out).length == 3, yt.clip(nocolor.out, 400));
    fs.remove_all(d);
};

def cases() -> [yt.Case] {
    let s = "ycc";
    let cs: [yt.Case] = [];
    foreach (p in SELF_HOSTED) { cs += yt.case_of(s, p, () => self_hosted(p)); };
    cs += yt.case_of(s, "ysh", ysh);
    cs += yt.case_of(s, "lint fix safety", lint_fix_safety);
    cs += yt.case_of(s, "optimization IR", optimization_ir);
    cs += yt.case_of(s, "optimization modes", optimization_modes);
    cs += yt.case_of(s, "hosted configuration example", hosted_config);
    cs += yt.case_of(s, "Paint example", paint_example);
    foreach (cc in yc.DRIVERS) {
        cs += yt.case_of(s, "warnings", () => warnings(cc));
        cs += yt.case_of(s, "check command", () => check_command(cc));
        cs += yt.case_of(s, "assert statements", () => assertions(cc));
        cs += yt.case_of(s, "test scopes", () => test_scopes_cli(cc));
        cs += yt.case_of(s, "PATH", () => via_path(cc));
    };
    foreach (e in cli_errors()) { cs += yt.case_of(s, e[0], () => cli_error(e[0], e[1], e[2:])); };
    cs += yt.case_of(s, "import depth", import_depth);
    cs += yt.case_of(s, "output to a device", output_to_device);
    cs += yt.case_of(s, "oom", oom);
    foreach (cc in yc.DRIVERS) { cs += yt.case_of(s, "many", () => many_errors(cc)); };
    cs += yt.case_of(s, "fifo", fifo);
    let nat = yc.ROOT + "/test/y/native/";
    cs += yt.case_of(s, "--emit=source", () => meta_dump(nat + "t01_arith.y", "--emit=source dump"));
    // a meta file whose top level prints nothing (it would print to ycc's stdout
    // before the dump), and one with a MID-TOKEN block
    cs += yt.case_of(s, "meta dump", () => meta_dump(nat + "t197_meta_field_name_ok.y", "--emit=source dump of a meta file"));
    cs += yt.case_of(s, "mid-token dump", () => meta_dump(nat + "t200_meta_mid_token.y", "--emit=source dump of a mid-token meta file"));
    cs += yt.case_of(s, "deep chain", deep_chain);
    cs += yt.case_of(s, "version and upgrade CLI", version_and_upgrade_cli);
    cs += yt.case_of(s, "dumps", dump_stages);
    cs += yt.case_of(s, "dump CLI", dump_cli_errors);
    cs += yt.case_of(s, "meta targets", meta_targets);
    cs += yt.case_of(s, "meta inputs", meta_inputs);
    cs += yt.case_of(s, "meta changed import", meta_changed_import);
    cs += yt.case_of(s, "meta CLI", meta_cli_errors);
    cs += yt.case_of(s, "meta execution deadline", meta_execution_limit);
    cs += yt.case_of(s, "explicit std import", explicit_std_import);
    cs += yt.case_of(s, "JSON diagnostics", json_diagnostics);
    cs += yt.case_of(s, "test progress", test_progress_cli);
    foreach (cc in yc.DRIVERS) { cs += yt.case_of(s, "diagnostic presentation", () => diag_presentation(cc)); };
    cs += yt.case_of(s, "meta reserved", meta_reserved);
    cs += yt.case_of(s, "meta build", meta_project);
    cs += yt.case_of(s, "overlays", overlays);
    foreach (cc in yc.DRIVERS) {
        cs += yt.case_of(s, "run --", () => run_args(cc));
        cs += yt.case_of(s, "run environment", () => run_env(cc));
        cs += yt.case_of(s, "heap", () => heap_paths(cc));
    };
    cs
};

export { cases };
