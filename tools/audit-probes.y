// audit-probes.y -- check the architecture audit regressions on Linux in a temporary project.
//
// Run from a built checkout with:
//   ./ynew run --gc=auto tools/audit-probes.y -- [--probe NAME ...]
//
// Uses the local ./ynew by default.  --probe may be repeated to select individual checks.
import fs;
import std.env;
import std.path;
import yt from "../src/tools/ytest/yt.y";

let ROOT = "";
let CC = "";
let STACK_OLD: [long; 2] = [0; 2];
let STACK_LIMITED = false;

def die(msg: str) -> void {
    if (STACK_LIMITED) {
        syscall(160, 3, &STACK_OLD[0]);
        STACK_LIMITED = false;
    };
    eprintln(msg);
    yt.cleanup();
    exit(1);
};

def require(ok: bool, msg: str) {
    if (!ok) { die(msg); };
};

def normalize(p: str) -> str {
    let cwd = match env.cwd() { { value: c } => c, { error: _ } => "." };
    let full = if (p.starts_with("/")) { p } else { cwd + "/" + p };
    let parts: [str] = [];
    foreach (seg in full.split("/")) {
        if (seg == "" || seg == ".") { continue; };
        if (seg == "..") {
            if (parts.length > 0) { parts.remove(parts.length - 1); };
        } else {
            parts += seg;
        };
    };
    "/" + join(parts, "/")
};

def put(path: str, text: str) {
    if let { error: e } = fs.write_text(path, text) {
        die("cannot write " + path + ": " + e.operation + " " + e.code as str);
    };
};

def read_text_or_die(path: str) -> str {
    match fs.read_text(path) {
        { value: s } => s,
        { error: e } => { die("cannot read " + path + ": " + e.operation + " " + e.code as str); "" }
    }
};

def compile_y(args: [str], cwd: str = "", must_pass: bool = true) -> yt.Res {
    let c = yt.raw_cmd([CC] + args);
    c.cwd = if (cwd != "") { cwd } else { ROOT };
    c.timeout = 60;
    let r = yt.run(c);
    if (must_pass && r.code != 0) {
        die("command failed (" + r.code as str + "): " + join([CC] + args, " ")
            + "\nstdout:\n" + r.out + "\nstderr:\n" + r.err);
    };
    r
};

def to_float(s: str, what: str) -> float {
    let parsed = s to float;
    if let some(v) = parsed { return v; };
    die("invalid " + what + ": " + s);
    0.0
};

def lifetime(work: str) {
    // Owned string assignment inside a generic loop is reclaimed by own.y in constant memory
    // even when a numeric specialization is called first.
    let owned = "def twice<T>(x: T) -> T { x + x }\n"
    + "let x = \"hi\"\n"
    + "let n = twice(5)\n"
    + "for i in 0..COUNT { x = twice(\"a\") }\n"
    + "println(n, \" \", x)\n";
    let source = work + "/generic_owned.y";
    put(source, owned.replace("COUNT", "100000"));
    let result = compile_y(["check", "--gc=never", "--diagnostics=json", source], must_pass: false);
    require(result.code == 0,
        "owned generic loop check failed: exit " + result.code as str + "\n" + result.err);
    println("owned generic loop --gc=never check exit 0");
    // Unproved repeated allocations through a generic string specialization must still report Y103
    // regardless of whether a numeric specialization is called before or after it.
    let unproved = "def twice<T>(x: T) -> T { x + x }\n"
    + "let m: {str => str} = {}\n"
    + "let start = heap_used()\n"
    + "for i in 0..COUNT { m[\"k\"] = twice(\"a\") }\n"
    + "let used = heap_used() - start\n"
    + "println(len(m), \" \", used)\n";
    source = work + "/generic.y";
    for marker in ["let start", "println"] {
        for n in [100000, 1000000] {
            put(source, unproved.replace("COUNT", n as str)
                .replace(marker, "let n = twice(5)\n" + marker));
            result = compile_y(["check", "--gc=never", "--diagnostics=json", source], must_pass: false);
            require(result.code == 1 && result.err.contains("Y103"),
                "numeric call before " + marker + " " + n as str + " check exit " + result.code as str
                + " expected 1 Y103\n" + result.err);
            println("numeric call before ", marker, " ", n, " check exit ", result.code, " Y103");
        };
    };
};

def cache(work: str) {
    let app = work + "/app";
    let std_dir = app + "/src/y/std";
    if let { error: e } = fs.make_dirs(std_dir) {
        die("cannot create " + std_dir + ": " + e.operation + " " + e.code as str);
    };
    put(app + "/y.toml", "[package]\nname = \"demo\"\nlib = \"lib.y\"\n[bin]\ndemo = \"main.y\"\n");
    put(app + "/main.y", "import demo;\nprintln(demo.foo(1))\n");
    put(app + "/lib.y", "import std.zlib;\ndef foo(x: long) -> long { zlib.adler32(b\"\") + x }\n");
    let original = read_text_or_die(ROOT + "/src/y/std/zlib.y");
    require(original.count("adler: long = 1") == 1, "expected one adler default in src/y/std/zlib.y");
    for phase in ["original", "edited", "clean"] {
        if (phase == "clean") {
            if let { error: e } = fs.rename(app + "/build", app + "/previous") {
                die("cannot rename build to previous: " + e.operation + " " + e.code as str);
            };
        };
        let text = if (phase == "original") { original } else { original.replace("adler: long = 1", "adler: long = 7") };
        put(std_dir + "/zlib.y", text);
        let build = compile_y(["build", "--offline", "--build-plan", "--std=source", "."], cwd: app);
        let decision = "";
        for line in yt.lines(build.err) {
            if (decision == "" && line.contains(" cache ")) { decision = line; };
        };
        require(decision != "", "no cache decision line in build plan:\n" + build.err);
        let demo = yt.raw_cmd([app + "/build/demo"]);
        demo.timeout = 0;
        let out_res = yt.run(demo);
        require(out_res.code == 0, "demo failed: exit " + out_res.code as str + "\n" + out_res.err);
        let output = out_res.out.trim();
        let want = if (phase == "original") { "2" } else { "8" };
        require(decision.contains("miss") && output == want,
            phase + ": decision '" + decision + "' output '" + output + "' expected miss/" + want);
        println(phase, " ", decision, " output ", output);
    };
};

def optimizer(work: str) {
    let source = work + "/ir.y";
    let names = ["wintgt", "tags", "wiretest", "optpass", "wir"];
    let files = ["target", "tags", "native", "optimize", "ir"];
    let imports = "";
    for i in 0..5 {
        imports += "import " + names[i] + " from \"" + ROOT + "/src/y/" + files[i] + ".y\";\n";
    };
    put(source, imports + "let load = [wir.F_MOV_I_R, 42, wir.R_RAX, 64, 0, 0, 0, 0]\n"
        + "let save = [wir.F_PUSH_R, wir.R_RAX, 64, 0, 0, 0, 0, 0]\n"
        + "let mix = [wir.F_XOR_R_R, wir.R_RCX, 64, wir.R_RAX, 64, 0, 0, 0]\n"
        + "let other = [wir.F_MOV_I_R, 7, wir.R_RCX, 64, 0, 0, 0, 0]\n"
        + "let pop = [wir.F_POP_R, wir.R_RDX, 64, 0, 0, 0, 0, 0]\n"
        + "let ret = [wir.F_RET, 0, 0, 0, 0, 0, 0, 0]\n"
        + "for mode in [\"speed\", \"size\"] {\n"
        + "    for next in [mix, other] {\n"
        + "        let body = optpass.optimize(load + save + next + pop + ret, mode)\n"
        + "        // A standalone compact load in size mode has a matching pop into RAX.\n"
        + "        let compact = body[8] == wir.F_POP_R && body[9] == wir.R_RAX\n"
        + "        println(mode, \" \", body[0] == wir.F_PUSH_I && !compact)\n"
        + "    }\n"
        + "}\n");
    println("Removed live load (XOR and MOV in each mode)");
    let result = compile_y(["run", "--gc=auto", source]).out.trim();
    println(result);
    require(result.split("\n") == ["speed false", "speed false", "size false", "size false"],
        "optimizer output: " + result);
};

def median(xs: [float]) -> float {
    let a: [float] = [];
    for x in xs { a += x; };
    let i = 1;
    while (i < a.length) {
        let x = a[i];
        let j = i - 1;
        while (j >= 0 && a[j] > x) {
            a[j + 1] = a[j];
            j -= 1;
        };
        a[j + 1] = x;
        i += 1;
    };
    let n = a.length;
    if (n % 2 == 1) { a[n / 2] } else { (a[n / 2 - 1] + a[n / 2]) / 2.0 }
};

def fmt_ms(v: float) -> str {
    let s = f"{v:.3f}";
    let end = s.length;
    while (end > 0 && s[end - 1] == '0') { end -= 1; };
    if (end > 0 && s[end - 1] == '.') { end += 1; };
    s[:end]
};

def parse_timing(stderr: str) -> [float] {
    let vals: [float] = [-1.0, -1.0, -1.0];
    for line in yt.lines(stderr) {
        if (line.starts_with("  ")) {
            let w = yt.words(line);
            if (w.length >= 3 && w[2] == "ms") {
                if (w[0] == "emit_fns") { vals[0] = to_float(w[1], "emit_fns time"); }
                else if (w[0] == "asm_parts") { vals[1] = to_float(w[1], "asm_parts time"); }
                else if (w[0] == "TOTAL") { vals[2] = to_float(w[1], "TOTAL time"); };
            };
        };
    };
    require(vals[0] >= 0.0 && vals[1] >= 0.0 && vals[2] >= 0.0,
        "--time output missing emit_fns/asm_parts/TOTAL:\n" + stderr);
    vals
};

def set_stack_limit() {
    if (syscall(97, 3, &STACK_OLD[0]) != 0) { die("getrlimit(RLIMIT_STACK) failed"); };
    let next: [long; 2] = [8 * 1024 * 1024, STACK_OLD[1]];
    if (syscall(160, 3, &next[0]) != 0) { die("setrlimit(RLIMIT_STACK) failed"); };
    STACK_LIMITED = true;
};

def restore_stack_limit() {
    if (STACK_LIMITED) {
        STACK_LIMITED = false;
        if (syscall(160, 3, &STACK_OLD[0]) != 0) { die("restoring RLIMIT_STACK failed"); };
    };
};

def measure_scaling(work: str) {
    let source = work + "/scale.y";
    for n in [2000, 4000, 8000] {
        let defs: [str] = ["def f0(x: long) -> long { x }\n"];
        for i in 1..n {
            defs += "def f" + i as str + "(x: long) -> long { f" + (i - 1) as str + "(x) }\n";
        };
        let call = "println(f" + (n - 1) as str + "(1))\n";
        let locals_y = "def calc(x: long) -> long {\nlet a0 = x\n";
        for i in 1..n {
            locals_y += "let a" + i as str + " = a" + (i - 1) as str + " + 1\n";
        };
        locals_y += "a" + (n - 1) as str + "\n}\nprintln(calc(1))\n";
        let rev: [str] = [];
        for i in 0..defs.length { rev += defs[defs.length - 1 - i]; };
        let shapes = ["callee first", "caller first", "locals"];
        let texts: [str] = [join(defs, "") + call, join(rev, "") + call, locals_y];
        for s in 0..3 {
            let shape = shapes[s];
            put(source, texts[s]);
            let check_res = compile_y(["check", source], must_pass: false);
            let status = check_res.code;
            require(status == 0,
                shape + " " + n as str + " check exit " + status as str + "\n" + check_res.err);
            let rows: [[float]] = [];
            for k in 0..5 {
                let result = compile_y(["--time", "--warnings=none", source, "-o", work + "/binary"]);
                rows += parse_timing(result.err);
            };
            let col0: [float] = [];
            let col1: [float] = [];
            let col2: [float] = [];
            for row in rows {
                col0 += row[0];
                col1 += row[1];
                col2 += row[2];
            };
            println(shape + " " + n as str + " 8 MiB check exit " + status as str
                + " compile ms {'emit_fns': " + fmt_ms(median(col0))
                + ", 'asm_parts': " + fmt_ms(median(col1))
                + ", 'TOTAL': " + fmt_ms(median(col2)) + "}");
        };
    };
};

def scaling(work: str) {
    set_stack_limit();
    measure_scaling(work);
    restore_stack_limit();
};

def sizes(work: str) {
    let out = work + "/binary";
    let targets = ["x64", "aarch64", "wasm"];
    let target_flags: [[str]] = [[], ["--arch=aarch64"], ["--target=web", "--emit=wasm"]];
    let goals = ["speed", "size"];
    let sources = yt.files(ROOT + "/bench/y", "", ".y");
    for t in 0..3 {
        let target = targets[t];
        let totals: [long; 2] = [0, 0];
        let larger = 0;
        for source in sources {
            let sizes: [long] = [];
            for g in 0..2 {
                compile_y(target_flags[t] + ["--gc=auto", "--optimize=" + goals[g], source, "-o", out]);
                let sz = match fs.size(out) {
                    { value: n } => n,
                    { error: e } => { die("cannot stat " + out + ": " + e.operation + " " + e.code as str); 0 }
                };
                sizes += sz;
                totals[g] += sz;
            };
            if (sizes[1] > sizes[0]) { larger += 1; };
        };
        require(larger == 0, target + " speed/size larger " + larger as str + " of " + len(sources) as str);
        println(target + " speed/size bytes " + totals as str + " larger " + larger as str
            + " of " + len(sources) as str);
    };
};

def bootstrap(work: str) {
    for path in ["bootstrap/ycc.c", "bootstrap/sources.json"] {
        let c = yt.raw_cmd(["git", "ls-files", "--error-unmatch", path]);
        c.cwd = ROOT;
        c.timeout = 0;
        let r = yt.run(c);
        if (r.code != 0) {
            eprint(r.out);
            eprint(r.err);
            die("git ls-files --error-unmatch " + path + " failed: exit " + r.code as str);
        };
        if (r.out != "") { print(r.out); };
        if (r.err != "") { eprint(r.err); };
    };
};

let ALL = ["lifetime", "cache", "stack", "optimize", "target-size", "bootstrap"];
let args = argv();
ROOT = path.dirname(path.dirname(normalize(if (args.length > 0) { args[0] } else { "tools/audit-probes.y" })));
CC = ROOT + "/ynew";

let selected: [str] = [];
let i = 1;
while (i < args.length) {
    let a = args[i];
    if (a == "-h" || a == "--help") {
        println("usage: audit-probes.y [-h] [--probe {" + join(ALL, ",") + "}]");
        println("");
        println("Check architecture audit regressions in a temporary project.");
        println("");
        println("options:");
        println("  -h, --help            show this help message and exit");
        println("  --probe NAME          run one probe (repeatable): " + join(ALL, ", "));
        exit(0);
    } else if (a == "--probe") {
        i += 1;
        if (i >= args.length) {
            eprintln("audit-probes.y: error: argument --probe: expected one argument");
            exit(2);
        };
        let name = args[i];
        if (!(name in ALL)) {
            eprintln("audit-probes.y: error: argument --probe: invalid choice: '" + name
                + "' (choose from '" + join(ALL, "', '") + "')");
            exit(2);
        };
        selected += name;
    } else if (a.starts_with("--probe=")) {
        let name = a[8:];
        if (!(name in ALL)) {
            eprintln("audit-probes.y: error: argument --probe: invalid choice: '" + name
                + "' (choose from '" + join(ALL, "', '") + "')");
            exit(2);
        };
        selected += name;
    } else {
        eprintln("audit-probes.y: error: unrecognized arguments: " + a);
        exit(2);
    };
    i += 1;
};

if (selected.length == 0) {
    for name in ALL { selected += name; };
};
let work = yt.tmp_dir("ycc-audit");
for name in selected {
    if (name == "lifetime") { lifetime(work); }
    else if (name == "cache") { cache(work); }
    else if (name == "stack") { scaling(work); }
    else if (name == "optimize") { optimizer(work); }
    else if (name == "target-size") { sizes(work); }
    else if (name == "bootstrap") { bootstrap(work); };
};
yt.cleanup();
