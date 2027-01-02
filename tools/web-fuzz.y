// web-fuzz.y [-n COUNT] [-j JOBS] [YCC [SEED...]]: random x86 functions, run
// natively and as wasm.
//
// usage: ./ycc run --gc=auto tools/web-fuzz.y -- [-n COUNT] [-j JOBS] [YCC [SEED...]]
//
// Each seed makes COUNT assembly functions out of the instructions and forms the
// encoder takes (flags, branches, loops entered in the middle, calls), adds them
// to a scratch copy of src/y, packs that with YCC (./ynew) and runs one program
// over them on both targets: 60 states of registers, xmm registers and memory
// for each function. The wasm module runs three times, once as it is, once with
// -g and once stopped and resumed at every fuel point. A function whose states
// hash differently is reported; its code is in the scratch tree, which is kept
// then, and `n FN` there prints its states.
import std.args;
import std.env;
import std.fs;
import std.io;
import std.path;
import std.random;
import yt from "../src/tools/ytest/yt.y";

const Q: [str] = ["rax", "rcx", "rdx", "rbx", "rsi", "rdi", "r8", "r9", "r10", "r11"];
const D: [str] = ["eax", "ecx", "edx", "ebx", "esi", "edi", "r8d", "r9d", "r10d", "r11d"];
const BNAMES: [str] = ["rax", "rcx", "rdx", "rbx"];
const ALL: { str } = set{ "e", "ne", "l", "ge", "le", "g", "b", "ae", "be", "a", "s", "ns", "p", "np" };
const CARRY = set{ "b", "ae" };
const NO_CF = ALL - set{ "b", "ae", "be", "a" };
const NO_OF = ALL - set{ "l", "ge", "le", "g" };
const NO_FLAGS: { str } = set{};
const IMM: [long] = [0, 1, -1, 2, 7, 8, 63, 64, 127, -128, 128, 255, 256, 257, 1023, 65535, 2147483647, -2147483648];
const SAVE: [str] = ["rcx", "rdx", "rbx", "rbp", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"];

// ── error helpers ───────────────────────────────────────────────────────

def die(msg: str) -> void {
    eprintln(msg);
    exit(1);
};

def io_failure(what: str, e: io.Error) -> str {
    "web-fuzz: " + what + ": " + e.operation + " (" + (e.code as str) + ")"
};

def read_file(path: str) -> Result<[byte], str> {
    match fs.read(path) {
        { value: b } => { value: b },
        { error: e } => { error: io_failure("cannot read " + path, e) }
    }
};

def write_file(path: str, data: [byte], mode: long = -1) -> Result<void, str> {
    if let { error: e } = fs.write(path, data, mode) {
        fail io_failure("cannot write " + path, e);
    };
    return;
};

def write_text(path: str, text: str) -> Result<void, str> {
    if let { error: e } = fs.write_text(path, text) {
        fail io_failure("cannot write " + path, e);
    };
    return;
};

def append_text(path: str, text: str) -> Result<void, str> {
    if let { error: e } = fs.append_text(path, text) {
        fail io_failure("cannot append " + path, e);
    };
    return;
};

def copy_tree(from: str, to: str) -> Result<void, str> {
    if let { error: e } = fs.make_dirs(to) {
        fail io_failure("cannot create " + to, e);
    };
    let names = match fs.list_dir(from) {
        { value: xs } => xs,
        { error: e } => { fail io_failure("cannot list " + from, e); }
    };
    for name in names {
        let src = from + "/" + name;
        let dst = to + "/" + name;
        if (fs.is_dir(src, false)) {
            try self(src, dst);
        } else {
            let data = try read_file(src);
            try write_file(dst, data);
        };
    };
    return;
};

def run_checked(argv: [str], cwd: str) -> Result<str, str> {
    let c = yt.raw_cmd(argv);
    c.cwd = cwd;
    c.timeout = 300;
    let r = yt.run(c);
    if (r.code != 0 || r.timed_out) {
        let detail = if r.timed_out { "timeout after 300 seconds" } else { "exit " + (r.code as str) };
        let err = if len(r.err) > 2000 { r.err[0:2000] } else { r.err };
        fail "web-fuzz: " + join(argv, " ") + ": " + detail + "\n" + err;
    };
    { value: r.out }
};

// ── random x86 function generator ───────────────────────────────────────

type Fn = {
    n: long,
    rng: random.Rng,
    out: [str],
    ok: { str },
    lab: long,
    depth: long
};

// Flag sets are immutable. Branch joins intersect snapshots; no copies needed.
def byte_name(r: str) -> str {
    if r == "rax" { "al" }
    else if r == "rcx" { "cl" }
    else if r == "rdx" { "dl" }
    else { "bl" }
};

def (f: Fn) br(n: long) -> long {
    random.below(f.rng, n)
};

def (f: Fn) chance(milli: long) -> bool {
    random.below(f.rng, 1000) < milli
};

def (f: Fn) e(x: str) -> void {
    f.out += "    " + x;
};

def (f: Fn) label() -> str {
    f.lab += 1;
    "yfz" + (f.n as str) + "_" + (f.lab as str)
};

def (f: Fn) q() -> str {
    "%" + Q[f.br(len(Q))]
};

def (f: Fn) mem() -> str {
    let ds: [long] = [0, 8, 16, 24, 32, 40];
    let os: [long] = [0, 0, 0, 24];
    let d = ds[f.br(len(ds))] - os[f.br(len(os))];
    let m = f.br(3);
    if m == 0 {
        (d as str) + "(%r12)"
    } else if m == 1 {
        (d as str) + "(%r12,%r13,8)"
    } else {
        (d as str) + "(%r12,%r13)"
    }
};

def (f: Fn) choose_cond(s: { str }) -> str {
    let xs = s.to_array();
    xs.sort((a, b) => a < b ? -1 : (a > b ? 1 : 0));
    xs[f.br(len(xs))]
};

def (f: Fn) flags() -> void {
    let k = f.br(1000);
    let a = f.q();
    let b = f.q();
    let im = "$" + (IMM[f.br(len(IMM))] as str);
    if (k < 420) {
        let ops: [str] = ["add", "sub", "and", "or", "xor", "cmp", "test", "cmp", "test"];
        let op = ops[f.br(len(ops))];
        let form = f.br(7);
        if (form == 0) {
            f.e(op + " " + im + ", " + b);
        } else if (form == 1) {
            f.e("cmp " + f.mem() + ", " + b);
        } else if (form == 2 && op != "test") {
            f.e(op + " " + im + ", " + f.mem());
        } else if (form == 3) {
            let i = f.br(10);
            let j = f.br(10);
            let xops: [str] = ["xor", "test"];
            f.e(xops[f.br(2)] + " %" + D[i] + ", %" + D[j]);
        } else if (form == 4) {
            f.e(op + " " + b + ", " + b);
        } else if (form == 5) {
            f.e(op + " " + im + ", %" + D[f.br(10)]);
        } else {
            f.e(op + " " + a + ", " + b);
        };
        f.ok = ALL;
    } else if (k < 540) {
        let xops: [str] = ["inc", "dec"];
        f.e(xops[f.br(2)] + " " + b);
        f.ok = "b" in f.ok ? ALL : NO_CF;
    } else if (k < 600) {
        f.e("neg " + b);
        f.ok = ALL;
    } else if (k < 740) {
        let shifts: [str] = ["shl", "shr", "sar"];
        let op = shifts[f.br(3)];
        let cs: [long] = [1, 1, 2, 3, 7, 31, 32, 33, 63];
        let c = cs[f.br(len(cs))];
        f.e(op + " $" + (c as str) + ", " + b);
        f.ok = c == 1 ? ALL : NO_OF;
    } else if (k < 800) {
        let shifts: [str] = ["shl", "shr", "sar"];
        let op = shifts[f.br(3)];
        let t = f.q();
        while t == "%rcx" { t = f.q(); };
        f.e(op + " %cl, " + t);
        f.ok = f.ok & NO_OF;
    } else if (k < 860) {
        f.e("imul " + a + ", " + b);
        f.ok = CARRY;
    } else if (k < 900) {
        let cs: [long] = [3, 10, -7, 1, 1000003];
        let c = cs[f.br(5)];
        let rs: [str] = ["%rcx", "%rbx", "%rsi", "%r9"];
        let r = rs[f.br(4)];
        f.e("mov $" + (c as str) + ", " + r);
        f.e("cqo");
        f.e("idiv " + r);
        f.ok = NO_FLAGS;
    } else {
        f.e("ucomisd %xmm" + (f.br(4) as str) + ", %xmm" + (f.br(4) as str));
        f.ok = ALL;
    };
};

def (f: Fn) plain() -> void {
    let k = f.br(1000);
    let a = f.q();
    let b = f.q();
    if (k < 160) {
        f.e("mov " + a + ", " + b);
    } else if (k < 240) {
        f.e("mov " + f.mem() + ", " + b);
    } else if (k < 320) {
        f.e("mov " + a + ", " + f.mem());
    } else if (k < 380) {
        f.e("mov $" + (IMM[f.br(len(IMM))] as str) + ", " + b);
    } else if (k < 480) {
        let form = f.br(3);
        if (form == 0) {
            f.e("lea " + (IMM[f.br(len(IMM))] as str) + "(" + a + "), " + b);
        } else if (form == 1) {
            let idx = f.q();
            let scales: [long] = [1, 2, 4, 8];
            f.e("lea (" + a + "," + idx + "," + (scales[f.br(4)] as str) + "), " + b);
        } else {
            let offs: [long] = [-8, 5, 1024];
            let off = offs[f.br(3)];
            let idx = f.q();
            let scales: [long] = [1, 2, 4, 8];
            f.e("lea " + (off as str) + "(" + a + "," + idx + "," + (scales[f.br(4)] as str) + "), " + b);
        };
    } else if (k < 540) {
        let r = BNAMES[f.br(4)];
        f.e("movzbq %" + byte_name(r) + ", " + b);
    } else if (k < 580) {
        f.e("movzbq " + f.mem() + ", " + b);
    } else if (k < 620) {
        let r = BNAMES[f.br(4)];
        f.e("movb %" + byte_name(r) + ", " + f.mem());
    } else if (k < 670) {
        f.e("not " + b);
    } else if (k < 730) {
        let i = f.br(10);
        let j = f.br(10);
        f.e("movl %" + D[i] + ", %" + D[j]);
    } else if (k < 760) {
        f.e("xchg " + a + ", " + f.mem());
    } else if (k < 820) {
        f.e("push " + a);
        f.e("pop " + b);
    } else if (k < 920) {
        let ops: [str] = ["addsd", "subsd", "mulsd", "divsd"];
        let op = ops[f.br(4)];
        let x = f.br(4);
        let y = f.br(4);
        f.e(op + " %xmm" + (x as str) + ", %xmm" + (y as str));
    } else if (k < 940) {
        let x = f.br(4);
        let y = f.br(4);
        f.e("sqrtsd %xmm" + (x as str) + ", %xmm" + (y as str));
    } else if (k < 970) {
        f.e("cvtsi2sd " + a + ", %xmm" + (f.br(4) as str));
    } else {
        f.e("cvttsd2si %xmm" + (f.br(4) as str) + ", " + b);
    };
};

def (f: Fn) use() -> void {
    if (f.ok.length == 0) { return; };
    let cc = f.choose_cond(f.ok);
    let r = BNAMES[f.br(4)];
    let br = byte_name(r);
    f.e("set" + cc + " %" + br);
    if (f.chance(600)) {
        f.e("movzbq %" + br + ", %" + r);
    };
};

def (f: Fn) skip() -> void {
    if (f.ok.length == 0) { f.flags(); };
    if (f.ok.length == 0) { return; };
    let l = f.label();
    f.e("j" + f.choose_cond(f.ok) + " " + l);
    let was = f.ok;
    f.body(f.br(3) + 1);
    if (f.chance(350)) {
        let m = f.label();
        f.e("jmp " + m);
        let mid = f.ok;
        f.out += l + ":";
        f.ok = was;
        f.body(f.br(3) + 1);
        f.out += m + ":";
        f.ok = f.ok & mid;
    } else {
        f.out += l + ":";
        f.ok = f.ok & was;
    };
};

def (f: Fn) loop() -> void {
    if (f.depth >= 3) { return; };
    f.depth += 1;
    f.e("push %r15");
    f.e("mov $" + ((f.br(4) + 1) as str) + ", %r15");
    let into = f.chance(250);
    let h = f.label();
    let m = f.label();
    let x = f.label();
    if (into) {
        if (f.ok.length == 0) {
            f.e("cmp %rax, %rcx");
            f.ok = ALL;
        };
        f.e("j" + f.choose_cond(f.ok) + " " + m);
    };
    let was = f.ok;
    f.out += h + ":";
    f.ok = f.ok & NO_CF;
    f.body(f.br(3) + 1);
    if (into) {
        f.out += m + ":";
        f.ok = f.ok & was;
    };
    f.body(f.br(3) + 1);
    let has_left = false;
    let left = NO_FLAGS;
    if (f.chance(300) && f.ok.length > 0) {
        f.e("j" + f.choose_cond(f.ok) + " " + x);
        left = f.ok;
        has_left = true;
    };
    f.e("dec %r15");
    if (f.chance(500)) {
        f.e("jg " + h);
    } else {
        f.e("jne " + h);
    };
    f.ok = NO_CF;
    f.out += x + ":";
    if (has_left) { f.ok = f.ok & left; };
    f.e("pop %r15");
    f.depth -= 1;
};

def (f: Fn) body(n: long) -> void {
    for _ in 0..n {
        let k = f.br(1000);
        if (k < 340) {
            f.flags();
        } else if (k < 600) {
            f.plain();
        } else if (k < 800) {
            f.use();
        } else if (k < 900) {
            f.skip();
        } else if (k < 960) {
            f.loop();
        } else {
            f.e("call yfz_help" + (f.br(2) as str));
            f.ok = NO_FLAGS;
        };
    };
};

type Gen = { asm: str, program: str };

def generate(seed: long, count: long) -> Gen {
    let rng = random.seeded(seed);
    let text: [str] = [
        "",
        "yfz_help0:",
        "    add %rax, %rcx",
        "    xor $5, %rdx",
        "    ret",
        "yfz_help1:",
        "    push %rbx",
        "    lea 3(%rax,%rbx,2), %rbx",
        "    imul %rbx, %rax",
        "    pop %rbx",
        "    addsd %xmm1, %xmm0",
        "    ret"
    ];
    for n in 0..count {
        let f: Fn = { n: n, rng: rng, out: [], ok: NO_FLAGS, lab: 0, depth: 0 };
        f.body(f.br(10) + 4);
        text += "y_fz_" + (n as str) + ":";
        for r in SAVE {
            text += "    push %" + r;
        };
        text += "    mov " + ((8 * len(SAVE) + 8) as str) + "(%rsp), %r14";
        text += "    lea 200(%r14), %r12";
        text += "    mov 80(%r14), %r13";
        for i in 0..len(Q) {
            text += "    mov " + ((8 * i) as str) + "(%r14), %" + Q[i];
        };
        for i in 0..4 {
            text += "    movsd " + ((88 + 8 * i) as str) + "(%r14), %xmm" + (i as str);
        };
        text += f.out;
        for i in 0..len(Q) {
            text += "    mov %" + Q[i] + ", " + ((8 * i) as str) + "(%r14)";
        };
        for i in 0..4 {
            text += "    movsd %xmm" + (i as str) + ", " + ((88 + 8 * i) as str) + "(%r14)";
        };
        for i in 0..len(SAVE) {
            text += "    pop %" + SAVE[len(SAVE) - 1 - i];
        };
        text += "    ret";
    };
    let y: [str] = [];
    y += "import math;";
    y += "let st: [long; 64] = [0; 64];";
    y += "let s = " + ((seed * 7919 + 1) as str) + ";";
    y += "def rnd() -> long { s = s ^ (s << 13); s = s ^ (s >>> 7); s = s ^ (s << 17); s }";
    y += "let nice = [0, 1, -1, 2, 255, 256, -128, 4294967295, 4294967296, 2147483647, -2147483648, 9223372036854775807, -9223372036854775807 - 1, 4607182418800017408, -4616189618054758400, 9218868437227405312, 9221120237041090560];";
    y += "def word() -> long { let r = rnd() & 7; if (r < 3) { nice[(rnd() >>> 3) % 17] } else if (r < 5) { (rnd() & 1023) - 512 } else if (r == 5) { math.fbits(((rnd() & 4095) as float) / 16.0 - 100.0) } else { rnd() } }";
    y += "def fill() -> void { for i in 0..64 { st[i] = word() }; st[10] = rnd() & 7; }";
    y += "def hash() -> long { let h = 7; for i in 0..64 { h = h * 1099511628211 ^ st[i] }; h }";
    for n in 0..count {
        y += "ndef fz" + (n as str) + "(p: *long) -> long = \"y_fz_" + (n as str) + "\";";
    };
    for n in 0..count {
        y += "def t" + (n as str) + "() -> void { let h = 0; for i in 0..60 { fill(); fz" + (n as str) + "(&st[0]); h = h * 31 + hash(); if (len(argv()) > 1 && argv()[1] == \"" + (n as str) + "\") { print(i, \":\"); for j in 0..64 { print(\" \", st[j]) }; println(\"\") } }; println(\"" + (n as str) + " \", h) }";
    };
    for n in 0..count {
        y += "t" + (n as str) + "();";
    };
    {
        asm: join(text, "\n") + "\n",
        program: join(y, "\n") + "\n"
    }
};

// ── one seed ────────────────────────────────────────────────────────────

def one_raw(ycc: str, bare: str, work: str, root: str, seed: long, count: long) -> Result<str, str> {
    let tree = work + "/" + (seed as str);
    try copy_tree(root + "/src/y", tree + "/src/y");
    try copy_tree(root + "/src/web", tree + "/src/web");
    // --std-pack also embeds the macOS host sources, even for a web run.
    try copy_tree(root + "/src/c", tree + "/src/c");
    let gen = generate(seed, count);
    try append_text(tree + "/src/y/arch/math.s", gen.asm);
    try write_text(tree + "/fz.y", gen.program);
    try run_checked([bare, "--std-pack", tree + "/pack"], tree);
    let base = try read_file(bare);
    let pack = try read_file(tree + "/pack");
    let cc_data = base[:];
    cc_data += pack;
    try write_file(tree + "/ycc", cc_data, 0o755);
    try run_checked([tree + "/ycc", "-o", "n", "fz.y"], tree);
    let want_text = try run_checked([tree + "/n"], tree);
    let want = want_text.split("\n");
    let host: [str] = ["bun", root + "/src/web/yhost.js", "run"];
    let names: [str] = ["wasm", "wasm -g", "wasm, fuel 1"];
    let cflags: [[str]] = [[], ["-g"], []];
    let rflags: [[str]] = [[], [], ["--fuel=1"]];
    let bad: [str] = [];
    for i in 0..3 {
        let compile_argv: [str] = [tree + "/ycc", "--target=web", "--emit=wasm"];
        compile_argv += cflags[i];
        compile_argv += ["-o", "w.wasm", "fz.y"];
        try run_checked(compile_argv, tree);
        let host_argv: [str] = host[:];
        host_argv += rflags[i];
        host_argv += ["w.wasm"];
        let got_text = try run_checked(host_argv, tree);
        let got = got_text.split("\n");
        let fns: [str] = [];
        let m = if len(want) < len(got) { len(want) } else { len(got) };
        for k in 0..m {
            let w = want[k];
            if (w != got[k]) {
                let ws = yt.words(w);
                fns += if len(ws) > 0 { ws[0] } else { "" };
            };
        };
        if (len(fns) > 0 || len(got) != count) {
            let shown = if len(fns) > 12 { fns[0:12] } else { fns };
            bad += names[i] + ": " + (len(fns) as str) + " of " + (len(got) as str) +
            " differ: " + join(shown, " ");
        };
    };
    if (len(bad) > 0) {
        { value: "bad\n" + tree + "\n" + join(bad, "; ") }
    } else {
        { value: "agree" }
    }
};

def one_seed(ycc: str, bare: str, work: str, root: str, seed: long, count: long) -> str {
    match one_raw(ycc, bare, work, root, seed, count) {
        { value: s } => s,
        { error: e } => "err\n" + e
    }
};

// ── CLI and scheduler ───────────────────────────────────────────────────

def absolute(cwd: str, p: str) -> str {
    if p.starts_with("/") { p } else { path.join(cwd, p) }
};

def script_root(cwd: str, program: str) -> str {
    path.dirname(path.dirname(absolute(cwd, program)))
};

def make_work(base: str) -> str {
    let pid = yt.getpid() as str;
    let stamp = (clock_us() % 1000000000) as str;
    let dir = base + "/web-fuzz." + pid + "." + stamp;
    let n = 0;
    while fs.exists(dir) {
        n += 1;
        dir = base + "/web-fuzz." + pid + "." + stamp + "." + (n as str);
    };
    if let { error: e } = fs.make_dirs(dir, 0o700) {
        die(io_failure("cannot create " + dir, e));
    };
    dir
};

def main(av: [str]) -> long {
    defer yt.cleanup();
    let parser = args.parser("web-fuzz.y", "random x86 functions, run natively and as wasm.", [
        { long: "n", short: "n", kind: args.NUM, help: "functions per seed" },
        { long: "j", short: "j", kind: args.NUM, help: "seeds at a time" }
        ], "[YCC [SEED...]]");
    let parse_result = parser.parse(av);
    if let { error: e } = parse_result {
        eprintln(parser.program + ": " + e.message);
        return 2;
    };
    let parsed = (parse_result as { value: args.Parsed }).value;
    if let some(h) = parsed.help {
        print(h);
        return 0;
    };
    let count = parsed.get_long("n", 150);
    let jobs = parsed.get_long("j", 3);
    if (count < 0) { eprintln("web-fuzz: -n must be nonnegative"); return 2; };
    if (jobs < 1) { eprintln("web-fuzz: -j must be positive"); return 2; };
    let pos = parsed.positional;
    let ycc_arg = if len(pos) > 0 { pos[0] } else { "./ynew" };
    let seeds: [long] = [];
    for i in 1..len(pos) {
        let opt = pos[i] to long;
        if opt == none {
            eprintln("web-fuzz: invalid seed: " + pos[i]);
            return 2;
        };
        seeds += opt!;
    };
    if (len(seeds) == 0) {
        let rng = random.seeded(clock_us() ^ (yt.getpid() * 7919));
        while (len(seeds) < 6) {
            let s = random.range(rng, 1, 999999);
            if (!(s in seeds)) { seeds += s; };
        };
    };
    let cwd = match env.cwd() {
        { value: p } => p,
        { error: e } => { die(io_failure("cannot get cwd", e)); "/" }
    };
    let ycc = absolute(cwd, ycc_arg);
    let root = script_root(cwd, av[0]);
    let base = env.get("TMPDIR") ?? "/tmp";
    if base == "" { base = "/tmp"; };
    let work = make_work(base);
    let bare = work + "/bare";
    let built = run_checked([ycc, "--gc=never", "-o", bare, "src/y/ycc.y"], root);
    if let { error: e } = built {
        eprintln("web-fuzz: kept " + work);
        eprintln(e);
        return 1;
    };
    let results = yt.par_map(len(seeds), jobs, (i: long) => one_seed(ycc, bare, work, root, seeds[i], count));
    let failed = false;
    for i in 0..len(results) {
        let r = results[i];
        let seed = seeds[i];
        if (r == "agree") {
            println("seed " + (seed as str) + ": " + (count as str) + " functions agree");
        } else if (r.starts_with("bad\n")) {
            let rest = r[4:];
            let cut = rest.index_of("\n");
            let tree = if cut >= 0 { rest[:cut] } else { rest };
            let detail = if cut >= 0 { rest[cut + 1:] } else { "" };
            println("seed " + (seed as str) + ": " + detail + " (kept " + tree + ")");
            failed = true;
        } else if (r.starts_with("err\n")) {
            eprintln("web-fuzz: kept " + work);
            eprintln(r[4:]);
            return 1;
        } else {
            eprintln("web-fuzz: kept " + work);
            eprintln("web-fuzz: worker failed for seed " + (seed as str) + ": " + r);
            return 1;
        };
    };
    if (failed) { return 1; };
    if let { error: e } = fs.remove_all(work) {
        eprintln(io_failure("cannot remove " + work, e));
        return 1;
    };
    0
};

exit(main(argv()));
