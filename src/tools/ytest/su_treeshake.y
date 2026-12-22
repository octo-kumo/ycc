// su_treeshake.y -- what a program does not use must not be in its binary.
//
// A RATCHET over test/treeshake: costs.txt is what an unused `import <unit>;`
// adds (the emitter brackets each global's initializer with ygiS_/ygiE_ marks
// and the link drops a pure range nothing reads; what is left is the purity
// rule keeping what has an effect), deadcode.txt the instructions a listing
// cannot execute (deadcode.y), shapes.txt the sizes a runtime addition moves
// first. Growth fails; shrinkage passes and says so, so the file can be lowered
// deliberately. Plus feature absence: a program that allocates nothing links
// no allocator, no collector and no string helper, and --gc=auto/always/never
// keep the collector exactly when they say.
import fs;
import path;
import yt;
import yc;
import deadcode;
import sort;

let TS = "";

def compile(cc: str, src: str, out: str) -> yt.Res {
    let c = yt.cmd([cc, src, "-o", out]);
    c.cwd = yc.ROOT;
    c.mem_kb = yc.PROG_MEM_KB;
    c.timeout = 30 * yt.SCALE;
    yt.run(c)
};

// The shaken --emit=asm text.
def listing(cc: str, src: str, flags: [str]) -> str {
    let c = yt.cmd([cc, "--emit=asm"] + flags + [src]);
    c.cwd = yc.ROOT;
    c.mem_kb = yc.PROG_MEM_KB;
    c.timeout = 30 * yt.SCALE;
    yt.run(c).out
};

// The function labels (`y_...:`) of a listing, sorted and unique.
def labels(s: str) -> [str] {
    let m: {str => bool} = {};
    foreach (l in s.split("\n")) {
        if (l.starts_with("y_")) {
            let i = 2;
            while (i < l.length && (deadcode.is_cont(l[i]) && l[i] != 46)) { i += 1; };
            if (i > 2 && i < l.length && l[i] == 58) { m[l[0:i + 1]] = true; };
        };
    };
    sort.sort_str(keys(m))
};

// `name number` lines of a ratchet file, comments skipped.
def table(file: str) -> [[str]] {
    let r: [[str]] = [];
    foreach (l in yt.lines(yt.read(TS + "/" + file))) {
        let w = yt.words(l);
        if (w.length == 2 && !l.starts_with("#")) { r += [w]; };
    };
    r
};

def ratchet(name: str, got: long, known: long, what: str, file: str) {
    if (got > known) {
        yt.fail(name + " " + got as str + what + " (was " + known as str + ")", "");
    } else if (got < known) {
        yt.pass(name + " " + got as str + what + ", DOWN from " + known as str + " (update " + file + ")");
    } else {
        yt.pass(name + " " + got as str + what);
    };
};

// Lines of s holding any of `pats`.
def matching(s: str, pats: [str]) -> [str] {
    let r: [str] = [];
    foreach (l in s.split("\n")) {
        foreach (p in pats) {
            if (l.contains(p)) { r += l; };
        };
    };
    r
};

// Linux runtime errors go to stderr and terminate with status 1.
def size_edges(cc: str, flag: str, tag: str, w: str) {
    let pair = "let a: [long; 2] = [1; 2]; ";
    let zero = "runtime error: division by zero\n";
    let bounds = "runtime error: index out of bounds\n";
    let cases = [
        ["variable divisor", "let x = syscall(39); println(1 / (x - x));", zero],
        ["zero remainder", "println(5 % 0);", zero],
        ["negative index", pair + "println(a[-1]);", bounds],
        ["upper bound", pair + "let p = &a[2]; println(*p);", bounds],
        ["empty", "let a: [byte; 0] = [0; 0]; println(a[0]);", bounds],
        ["aliased counter", pair + "for i in 0..2 { let p = &i; *p = 2; println(a[i]); };", bounds],
        ["assigned counter", pair + "for i in 0..2 { i += 2; a[i] = 3; };", bounds],
        ["cast", yt.read(yc.ROOT + "/test/y/native/t153_union_cast.y"), yt.read(yc.ROOT + "/test/y/native/t153_union_cast.expected")],
        ["overflow", "let n = 0; def f() -> long { n++; 0x8000000000000000 }; println(f() / -1); println(f() % -1); println(n);",
            "-9223372036854775808\n0\n2\n"]
    ];
    foreach (row in cases) {
        let what = tag + " " + flag + " " + row[0];
        yt.write(w + "/edge.y", row[1]);
        let build = yt.run(yt.raw_cmd([cc, flag, w + "/edge.y", "-o", w + "/edge"]));
        if (build.code != 0) { yt.fail(what, build.err); continue; };
        let r = yt.run(yt.raw_cmd([w + "/edge"]));
        let trap = index_of(row[2], "runtime error:");
        let output = if (trap < 0) { row[2] } else { row[2][:trap] };
        let error = if (trap < 0) { "" } else { row[2][trap:] };
        yt.check(what, r.code == (trap < 0 ? 0 : 1) && r.err == error && r.out == output,
            r.code as str + " " + r.out + r.err);
    };
};

// Use the public default for the size probes. The PID probes return the
// child's own pid (or a function of it), truncated by Linux to eight bits.
def size_probes(cc: str, tag: str, w: str) {
    let dir = TS + "/size/";
    let bin = w + "/probe";
    foreach (mode in ["speed", "size"]) {
        let flag = "-O" + mode;
        size_edges(cc, flag, tag, w);
        let total = 0;
        foreach (line in yt.lines(yt.read(dir + "limits.txt"))) {
            if (line.starts_with("#") || line == "") { continue; };
            let row = yt.words(line);
            let name = row[0];
            let src = dir + name + ".y";
            let what = tag + " " + flag + " " + name;
            let build = yt.run(yt.raw_cmd([cc, flag, src, "-o", bin]));
            if (!yt.check(what + " builds", build.code == 0, build.err)) { continue; };
            let n = yt.size(bin);
            total += n;
            ratchet(what, n, yt.num(row[if (mode == "speed") { 1 } else { 2 }], 0), " bytes", "size/limits.txt");
            let asm = yt.run(yt.raw_cmd([cc, flag, "--emit=asm", src]));
            let kept = matching(asm.out, ["y_div_zero:", "y_oob:", "ystr_cast:", "y_region_auto_enter:", "y_alloc:"]);
            // The fixed array in visit lives in its stack frame. Only the region helper remains.
            let local = name == "local";
            yt.check(what + " helpers", asm.code == 0 && kept.length == (local ? 1 : 0)
                && (!local || "y_region_auto_enter:" in kept), asm.err + join(kept, " "));
            let proc = yt.start(yt.raw_cmd([bin]));
            let run = yt.wait(proc);
            let code = 42;
            if (name == "input") { code = proc.pid; }
            else if (name == "div") { code = proc.pid / 10; }
            else if (name == "mod") { code = proc.pid % 10; }
            else if (name == "exit" || name == "buffer") { code = 0; };
            let output = "";
            if (name == "buffer") { for i in 0..300 { output += chr(0); }; };
            yt.check(what + " result", run.code == (code & 255) && run.out == output && run.err == "",
                "exit " + run.code as str + ", stdout bytes " + len(run.out) as str + " " + run.err);
        };
        yt.say(tag + " " + flag + " total " + total as str + " bytes");
    };
};

def one(cc: str) {
    let tag = "treeshake [" + path.basename(cc) + "]";
    let w = yt.tmp_dir("ts");
    let min = TS + "/minimal.y";
    let m = compile(cc, min, w + "/min");
    if (m.code != 0) {
        yt.fail(tag + " minimal compiles", yt.clip(m.out, 200));
        return;
    };
    let base = yt.size(w + "/min");
    let min_labels = labels(listing(cc, min, []));
    // 1. an import whose functions are never called adds no FUNCTION
    yt.write(w + "/imports.y", "import math;\nimport regex;\nimport fs;\nprintln(7);\n");
    if (compile(cc, w + "/imports.y", w + "/imports").code != 0) {
        yt.fail(tag + " imports compiles", "");
    } else {
        let il = labels(listing(cc, w + "/imports.y", []));
        let extra: [str] = [];
        foreach (l in il) {
            if (!(l in min_labels)) { extra += l; };
        };
        yt.check(tag + " unused imports keep no function", il == min_labels, join(extra, " "));
    };
    // 2. each unit's recorded cost
    foreach (row in table("costs.txt")) {
        yt.write(w + "/one.y", "import " + row[0] + ";\nprintln(7);\n");
        let r = compile(cc, w + "/one.y", w + "/one");
        if (r.code != 0) {
            yt.fail(tag + " import " + row[0] + " compiles", yt.clip(r.out, 200));
        } else {
            ratchet(tag + " unused import " + row[0] + " costs", yt.size(w + "/one") - base, yt.num(row[1], 0), " bytes", "costs.txt");
        };
    };
    // 3. reported, not gated: what the program's own dead code costs
    let dead = TS + "/dead.y";
    if (compile(cc, dead, w + "/dead").code == 0) {
        let noimp: [str] = [];
        foreach (l in yt.read(dead).split("\n")) {
            if (!l.starts_with("import ")) { noimp += l; };
        };
        yt.write(w + "/dead_noimp.y", join(noimp, "\n"));
        compile(cc, w + "/dead_noimp.y", w + "/dead_noimp");
        yt.say("  [" + path.basename(cc) + "] dead.y " + yt.size(w + "/dead") as str + " bytes (+"
            + (yt.size(w + "/dead") - base) as str + ", of which " + (yt.size(w + "/dead_noimp") - base) as str
            + " is its OWN dead code)");
    } else {
        yt.fail(tag + " dead.y compiles", "");
    };
    // 4. feature absence: hello.y allocates nothing, so no allocator call and no
    // collector block; println("literal") needs no string helper
    let hello = listing(cc, TS + "/hello.y", []);
    let gcs = matching(hello, ["call y_alloc", "jmp y_alloc", "y_gc_collect:", "y_gc_maybe:", "collector:"]);
    yt.check(tag + " hello.y carries no allocator and no collector", gcs.length == 0, yt.clip(join(gcs, " "), 300));
    let hs = matching(hello, ["y_put_hstr", "y_print_hstr"]);
    yt.check(tag + " hello.y prints a literal without the string helpers", hs.length == 0, yt.clip(join(hs, " "), 300));
    let fc = compile(cc, TS + "/foreach_capture.y", w + "/fc");
    let fco = if (fc.code == 0) { yc.run_bin(w + "/fc", [], "", 10).out } else { "" };
    yt.check(tag + " capturing and nested literal closures still work", fco == "5\n6\n9\n", yt.clip(fco, 200));
    let local = compile(cc, TS + "/foreach_local.y", w + "/local");
    let total = if (local.code == 0) { yc.run_bin(w + "/local", [], "", 10).out } else { "" };
    yt.check(tag + " foreach updates its captured accumulator", total == "10\n", yt.clip(total, 200));
    yt.check(tag + " println(variable) still links the string helper",
        listing(cc, TS + "/print_var.y", []).contains("y_print_hstr"), "");
    // 4b. --gc: one allocation outside any loop needs no collector under auto
    let once = TS + "/alloc_once.y";
    yt.check(tag + " --gc=auto omits the collector for a one-shot allocation",
        !listing(cc, once, []).contains("y_gc_collect:"), "");
    yt.check(tag + " --gc=always keeps the collector", listing(cc, once, ["--gc=always"]).contains("y_gc_collect:"), "");
    yt.check(tag + " --gc=never drops the collector",
        !listing(cc, TS + "/forloop.y", ["--gc=never"]).contains("y_gc_collect:"), "");
    let o1 = compile(cc, once, w + "/once");
    let c2 = yt.cmd([cc, "--gc=always", once, "-o", w + "/onceal"]);
    c2.cwd = yc.ROOT;
    let o2 = yt.run(c2);
    if (o1.code == 0 && o2.code == 0) {
        let a = yc.run_bin(w + "/once", [], "", 10);
        let b = yc.run_bin(w + "/onceal", [], "", 10);
        yt.check(tag + " --gc builds print the same thing", a.out == b.out, yt.clip(a.out, 200));
    } else {
        yt.fail(tag + " --gc builds run", "");
    };
    // 5. dead-code ratchet
    foreach (row in table("deadcode.txt")) {
        let d = deadcode.scan(listing(cc, TS + "/" + row[0], []), false);
        ratchet(tag + " " + row[0], d.n, yt.num(row[1], 0), " unreachable instructions", "deadcode.txt");
    };
    size_probes(cc, tag, w);
    // 6. size ratchet
    foreach (row in table("shapes.txt")) {
        let src = TS + "/" + row[0];
        if (fs.is_file(src)) {
            let r = compile(cc, src, w + "/shape");
            if (r.code != 0) {
                yt.fail(tag + " " + row[0] + " compiles", yt.clip(r.out, 200));
            } else {
                ratchet(tag + " " + row[0], yt.size(w + "/shape"), yt.num(row[1], 0), " bytes", "shapes.txt");
            };
        };
    };
    // The shared closure-call path adds at most 21 static instructions.
    let nfor = insns(listing(cc, TS + "/forloop.y", []));
    let nfe = insns(listing(cc, TS + "/foreach.y", []));
    yt.check(tag + " foreach " + nfe as str + " instructions vs " + nfor as str + " raw-loop", nfe <= nfor + 21,
        "foreach is " + nfe as str + " instructions vs " + nfor as str + " for the raw loop");
    fs.remove_all(w);
};

// Instruction lines: indented, starting with a lower-case letter.
def insns(s: str) -> long {
    let n = 0;
    foreach (l in s.split("\n")) {
        let t = l.trim_start();
        if (t.length < l.length && t.length > 0 && t[0] >= 97 && t[0] <= 122) { n += 1; };
    };
    n
};

// Compile identical sources with each goal. Report absolute sizes so
// additions to the compiler itself are visible without freezing its size.
def compiler_size() {
    let w = yt.tmp_dir("ts-self");
    let sizes: [long] = [];
    foreach (mode in ["speed", "size"]) {
        let bin = w + "/" + mode;
        let build = yt.run(yt.raw_cmd([yc.YREF, "-O" + mode, yc.ROOT + "/src/y/ycc.y", "-o", bin]));
        if (!yt.check(mode + " compiler builds", build.code == 0, build.err)) { break; };
        sizes += yt.size(bin);
        let run = yt.run(yt.raw_cmd([bin, TS + "/size/div.y", "-o", bin + ".out"]));
        if (!yt.check(mode + " compiler runs", run.code == 0 && run.out == "" && run.err == "", run.err)) { break; };
    };
    if (sizes.length == 2) {
        yt.check("compiler speed " + sizes[0] as str + " bytes, size " + sizes[1] as str + " bytes",
            sizes[1] <= sizes[0], "size build grew past speed build");
        yt.check("both compilers emit identical code", yt.same_file(w + "/speed.out", w + "/size.out"), "");
    };
    fs.remove_all(w);
};

def cases() -> [yt.Case] {
    TS = yc.ROOT + "/test/treeshake";
    [yt.case_of("treeshake", "cycc", () => one(yc.CYCC)), yt.case_of("treeshake", "ref", () => one(yc.YREF)),
        yt.case_of("treeshake", "compiler", () => compiler_size())]
};

export { cases };
