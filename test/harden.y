// harden.y -- opt-in native hardening checks. Run with:
//   ./ynew run --gc=auto test/harden.y -- ./ynew
// on Linux x86-64.  Optional gdb and qemu-aarch64 add fault injection and
// AArch64 execution.
import fs;
import std.env;
import std.path;
import std.struct;
import yt from "../src/tools/ytest/yt.y";

const SIGILL = 4;
const SIGTRAP = 5;
const SIGSEGV = 11;

let CC = "";
let NATIVE = "";
let QEMU = "";
let work = "";
let main = "";
let exe = "";

type Phdr = { kind: long, flags: long, off: long, vaddr: long, paddr: long,
    filesz: long, memsz: long, align: long };
type Section = { va: long, raw: long, flags: long };
type MapEntry = { lo: long, hi: long, perm: str };

def die(msg: str) -> void {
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

def read_or_die(path: str) -> str {
    match fs.read_text(path) {
        { value: s } => s,
        { error: e } => { die("cannot read " + path + ": " + e.operation + " " + e.code as str); "" }
    }
};

def bytes_or_die(path: str) -> [byte] {
    match fs.read(path) {
        { value: b } => b,
        { error: e } => { die("cannot read " + path + ": " + e.operation + " " + e.code as str); [] }
    }
};

def make_dir_or_die(path: str) {
    if let { error: e } = fs.make_dir(path) {
        die("cannot create " + path + ": " + e.operation + " " + e.code as str);
    };
};

def tail(s: str, n: long) -> str {
    if (s.length <= n) { s } else { s[s.length - n:] }
};

def run_cmd(argv: [str], status: long = 0, stack_kb: long = 0) -> str {
    let c = if (stack_kb > 0) {
        yt.raw_cmd(["/bin/sh", "-c", "ulimit -s " + stack_kb as str + "; exec \"$@\"", "sh"] + argv)
    } else {
        yt.raw_cmd(argv)
    };
    c.cwd = work;
    c.timeout = 60;
    let r = yt.run(c);
    let want = if (status < 0) { 128 - status } else { status };
    if (r.code != want) {
        die("command failed: " + join(argv, " ") + "\n  exit " + r.code as str + ", expected " + want as str
            + "\n  stdout: " + yt.clip(tail(r.out, 500), 500)
            + "\n  stderr: " + yt.clip(tail(r.err, 500), 500));
    };
    if (status == 0) { r.out } else { r.err }
};

def build(flags: [str], src: str = "main.y") -> [byte] {
    run_cmd([CC, "--gc=auto"] + flags + ["-o", exe, src]);
    bytes_or_die(exe)
};

def at(data: [byte], off: long, n: long) -> long {
    if (off < 0 || n < 0 || off > data.length - n) {
        die("truncated binary: offset " + off as str + " length " + n as str
            + " size " + data.length as str);
    };
    yt.le(data, off, n)
};

def word(data: [byte], off: long) -> long { at(data, off, 4) };

def has_bytes(data: [byte], pat: [byte]) -> bool {
    if (pat.length == 0) { return true; };
    if (pat.length > data.length) { return false; };
    for i in 0..data.length - pat.length + 1 {
        let ok = true;
        for j in 0..pat.length {
            if (data[i + j] != pat[j]) { ok = false; break; };
        };
        if (ok) { return true; };
    };
    false
};

def hex_long(s: str) -> long {
    require(s.length > 0, "empty hexadecimal number");
    let v = 0;
    for i in 0..s.length {
        let c = s[i];
        let d = if (c >= 48 && c <= 57) { c - 48 }
        else if (c >= 97 && c <= 102) { c - 87 }
        else if (c >= 65 && c <= 70) { c - 55 }
        else { -1 };
        require(d >= 0, "invalid hexadecimal number '" + s + "'");
        v = v * 16 + d;
    };
    v
};

def dec_long(s: str, what: str) -> long {
    let parsed = s.trim() to long;
    if let some(v) = parsed { return v; };
    die("invalid decimal " + what + ": '" + s + "'");
    0
};

def elf(data: [byte], arm: bool = false, sealed: bool = false) {
    require(data.length >= 6 && data[:6] == b"\x7fELF\x02\x01", "ELF magic or class is wrong");
    require(at(data, 16, 2) == 3 && at(data, 18, 2) == (if arm { 183 } else { 62 }),
        "ELF type or machine is wrong");
    let entry = at(data, 24, 8);
    let phoff = at(data, 32, 8);
    let phentsize = at(data, 54, 2);
    let phnum = at(data, 56, 2);
    let headers: [Phdr] = [];
    for i in 0..phnum {
        let b = phoff + i * phentsize;
        headers += { kind: at(data, b, 4), flags: at(data, b + 4, 4), off: at(data, b + 8, 8),
            vaddr: at(data, b + 16, 8), paddr: at(data, b + 24, 8), filesz: at(data, b + 32, 8),
            memsz: at(data, b + 40, 8), align: at(data, b + 48, 8) };
    };
    let loads: [Phdr] = [];
    let load_flags: [long] = [];
    let no_dynamic = true;
    let has_stack = false;
    let note_offs: [long] = [];
    for h in headers {
        if (h.kind == 1) { loads += h; load_flags += h.flags; };
        if (h.kind == 2 || h.kind == 3) { no_dynamic = false; };
        if (h.kind == 0x6474e551 && h.flags == 6) { has_stack = true; };
        if (h.kind == 0x6474e553) { note_offs += h.off; };
    };
    require(load_flags == [4, 5, 4, 6], "ELF load segment flags: " + load_flags as str);
    require(loads[0].vaddr == 0 && loads[1].vaddr <= entry && entry < loads[1].vaddr + loads[1].filesz,
        "ELF entry point is outside the executable load segment");
    for h in loads {
        require(h.align > 0 && h.off % h.align == h.vaddr % h.align,
            "ELF load segment is not aligned");
    };
    require(no_dynamic, "ELF has PT_DYNAMIC or PT_INTERP");
    require(has_stack, "ELF lacks a non-executable GNU stack");
    require(note_offs.length == 1,
        "ELF expected one GNU property segment, got " + note_offs.length as str);
    let note = note_offs[0];
    let note_found = false;
    for h in headers { if (h.kind == 4 && h.off == note) { note_found = true; }; };
    require(note_found, "ELF GNU property segment has no matching PT_NOTE");
    require(at(data, note + 16, 4) == (if arm { 0xc0000000 } else { 0xc0000002 }),
        "ELF GNU property type is wrong");
    require(at(data, note + 24, 4) == (if sealed && !arm { 1 } else { 3 }),
        "ELF GNU property flags are wrong");
    require(at(data, entry, 4) == (if arm { 0xd50324df } else { 0xfa1e0ff3 }),
        "ELF entry instruction is wrong");
    if (arm && !sealed) {
        require(has_bytes(data, struct.unhex("3f2303d5"))
            && has_bytes(data, struct.unhex("bf2303d5")),
            "ARM ELF lacks the expected BTI instructions");
    };
};

def pe(data: [byte]) {
    let hdr = word(data, 60);
    require(hdr + 4 <= data.length && data[hdr:hdr + 4] == b"PE\x00\x00", "PE signature is wrong");
    let count = at(data, hdr + 6, 2);
    let size = at(data, hdr + 20, 2);
    let flags = at(data, hdr + 22, 2);
    let opt = hdr + 24;
    require((flags & 1) == 0, "PE image is marked relocatable");
    require((at(data, opt + 70, 2) & 0x560) == 0x560,
        "PE DLL characteristics lack NX/ASLR/high entropy");
    let sections: { str => Section } = {};
    for i in 0..count {
        let p = opt + size + 40 * i;
        at(data, p, 40);
        let nbytes = data[p:p + 8];
        let n = 8;
        while (n > 0 && nbytes[n - 1] == 0) { n -= 1; };
        let name = from_bytes(nbytes[:n]);
        let sflags = word(data, p + 36);
        require((sflags & 0xa0000000) != 0xa0000000,
            "PE section " + name + " has invalid flags");
        sections[name] = { va: word(data, p + 12), raw: word(data, p + 20), flags: sflags };
    };
    let rdata = match sections[".rdata"] {
        some(s) => s,
        none => { die("PE has no .rdata section"); { va: 0, raw: 0, flags: 0 } }
    };
    require((rdata.flags & 0xe0000000) == 0x40000000, "PE .rdata is not read-only");
    let reloc = match sections[".reloc"] {
        some(s) => s,
        none => { die("PE has no .reloc section"); { va: 0, raw: 0, flags: 0 } }
    };
    require(at(data, opt + 112 + 5 * 8, 4) == reloc.va
        && at(data, opt + 112 + 5 * 8 + 4, 4) == 8,
        "PE relocation data directory is wrong");
    require(at(data, reloc.raw, 4) == 4096 && at(data, reloc.raw + 4, 4) == 8,
        "PE relocation block is wrong");
};

def driver() {
    put(main, "def twice(x: long) { x * 2 } println(twice(21))\n");
    require(build([]) == build(["--harden=none"]), "default and --harden=none binaries differ");
    require(build(["--harden"]) == build(["--harden=standard,zero,-zero"]),
        "--harden and explicit standard,zero,-zero binaries differ");
    require(run_cmd([CC, "run", "--harden", main]) == "42\n", "ycc run --harden output is wrong");
    let bad_flags: [[str]] = [
        ["--harden="],
        ["--harden=nx,"],
        ["--harden=strict,-typo"],
        ["--harden=strict", "--ob"],
        ["--harden=nodump", "--target=win"],
        ["--harden", "--target=kernel"],
        ["--harden", "--target=web"],
    ];
    let bad_msgs = ["non-empty", "non-empty", "unknown --harden", "conflicts", "require Linux", "hosted", "hosted"];
    for i in 0..bad_flags.length {
        let err = run_cmd([CC] + bad_flags[i] + [main], status: 1);
        require(err.contains(bad_msgs[i]),
            "--harden rejection for " + join(bad_flags[i], " ") + " lacked '" + bad_msgs[i] + "': " + err);
    };
    require(run_cmd([CC, "--gc=auto", "--harden", "--target=win", NATIVE + "/t160_threads.y"], status: 1)
        .contains("fork()"), "Windows --harden did not reject fork()");
    for mode in ["nx", "pie", "clash", "relro", "canary=all", "cet", "cfi", "heap",
        "zero", "mdwe", "nodump", "overflow", "strict"] {
        build(["--harden=" + mode]);
        let out = run_cmd([exe]);
        require(out == "42\n", "--harden=" + mode + " output: " + out);
    };
    let extras: [[str]] = [[], ["--ob", "--ob-seed=7"]];
    let arches: [[str]] = [[], ["--arch=aarch64"]];
    for extra in extras {
        pe(build(["--target=win", "--harden"] + extra));
        for arch in arches {
            elf(build(["--harden"] + arch + extra), arch.length > 0, extra.length > 0);
            if (arch.length == 0 || QEMU != "") {
                let argv = if (arch.length > 0) { [QEMU, exe] } else { [exe] };
                let out = run_cmd(argv);
                require(out == "42\n", "running " + join(argv, " ") + " output: " + out);
            };
        };
    };
    for arch in arches {
        elf(build(["--harden=strict", "--pack"] + arch), arch.length > 0, false);
        if (arch.length == 0 || QEMU != "") {
            let argv = if (arch.length > 0) { [QEMU, exe] } else { [exe] };
            let out = run_cmd(argv);
            require(out == "42\n", "running packed " + join(argv, " ") + " output: " + out);
        };
    };
    println("Passed driver, standalone pack, sealed images, ELF and PE");
};

def project() {
    let dep = work + "/dep";
    make_dir_or_die(dep);
    put(dep + "/y.toml", "[package]\nname = \"dep\"\nlib = \"lib.y\"\n");
    put(dep + "/lib.y", "def add(n: long) -> long { n + 1 }\n");
    put(main, "import dep;\nprintln(dep.add(9223372036854775807))\n");
    let manifest = work + "/y.toml";
    put(manifest, "[package]\nname = \"app\"\nharden = \"standard,overflow\"\n"
        + "[bin]\napp = \"main.y\"\n[dependencies]\ndep = { path = \"dep\" }\n");
    let app = work + "/build/app";
    run_cmd([CC, "build", work]);
    elf(bytes_or_die(app));
    run_cmd([app], status: -SIGILL);
    run_cmd([CC, "build", "--harden=none", work]);
    require(run_cmd([app]) == "-9223372036854775808\n", "overflow override output is wrong");
    run_cmd([CC, "build", work]);
    run_cmd([app], status: -SIGILL);
    if let { error: e } = fs.remove_file(manifest) {
        die("cannot remove manifest: " + e.operation + " " + e.code as str);
    };
    println("Passed package policy, overrides and cached dependency arithmetic");
};

def perm_of(entries: [MapEntry], addr: long) -> str {
    for e in entries {
        if (e.lo <= addr && addr < e.hi) { return e.perm; };
    };
    "?"
};

def mappings() {
    put(main, "let b: [byte] = [0; 5000000]; println(ptr_addr(&b[0]));\n"
        + "println(ptr_addr(\"read only\")); readline(); println(len(b));\n");
    let err = run_cmd([CC, "--harden=strict", "--gc=auto", main], status: 1);
    require(err.contains("--no-raw"), "strict raw access rejection lacked --no-raw: " + err);
    build(["--harden=standard,heap", "-g"]);
    let symbols = run_cmd(["nm", exe]);
    let cookie = -1;
    for line in yt.lines(symbols) {
        if (line.ends_with(" y_stack_canary")) {
            require(cookie < 0, "multiple y_stack_canary symbols");
            let w = yt.words(line);
            require(w.length > 0, "malformed nm line for y_stack_canary: " + line);
            cookie = hex_long(w[0]);
        };
    };
    require(cookie >= 0, "y_stack_canary symbol not found");

    let bases: [long] = [];
    for iter in 0..5 {
        let fifo = yt.tmp("maps-fifo");
        let bfifo = bytes(fifo);
        bfifo += 0;
        let mk = syscall(133, &bfifo[0], 0o10600, 0);
        require(mk == 0, "cannot create FIFO " + fifo + ": " + mk as str);
        let outpath = yt.tmp("maps-out");
        let c = yt.raw_cmd([exe]);
        c.cwd = work;
        c.stdin = fifo;
        c.out = outpath;
        c.timeout = 5;
        let p = yt.start(c);
        require(p.pid > 0, "cannot start " + exe);
        let bf = bytes(fifo);
        bf += 0;
        let wfd = syscall(2, &bf[0], 1, 0);
        if (wfd < 0) {
            yt.kill(p);
            die("cannot open FIFO " + fifo + " for writing: " + wfd as str);
        };
        let deadline = clock_us() + 5000000;
        let output = "";
        while (true) {
            output = yt.read(outpath);
            if (output.count("\n") >= 2) { break; };
            if (!yt.alive(p)) { break; };
            if (clock_us() > deadline) {
                syscall(3, wfd);
                yt.kill(p);
                die("timed out waiting for mapping probe addresses");
            };
            yt.sleep_us(1000);
        };
        let lines = output.split("\n");
        let bad = "";
        if (!output.ends_with("\n") || lines.length < 2) {
            bad = "mapping probe did not print two complete addresses: '" + output + "'";
        };
        let buf = 0;
        let ro_addr = 0;
        if (bad == "") {
            let pb = lines[0].trim() to long;
            let pt = lines[1].trim() to long;
            if (pb != none && pt != none) {
                buf = pb!;
                ro_addr = pt!;
            } else {
                bad = "mapping probe printed non-numeric addresses: '" + output + "'";
            };
        };
        if (bad != "") {
            syscall(3, wfd);
            yt.kill(p);
            die(bad);
        };

        let maps_text = read_or_die("/proc/" + p.pid as str + "/maps");
        let rows: [str] = [];
        let entries: [MapEntry] = [];
        for row in yt.lines(maps_text) {
            let w = yt.words(row);
            if (w.length >= 2) {
                let dash = w[0].index_of("-");
                if (dash > 0) {
                    rows += row;
                    entries += { lo: hex_long(w[0][:dash]), hi: hex_long(w[0][dash + 1:]), perm: w[1] };
                };
            };
        };
        let base = -1;
        for i in 0..entries.length {
            if (rows[i].ends_with(exe)) { base = entries[i].lo; break; };
        };
        let good = base >= 0;
        let base_perm = if (base >= 0) { perm_of(entries, base + cookie) } else { "" };
        let text_perm = perm_of(entries, ro_addr);
        good = good && base_perm == "r--p" && text_perm == "r--p";
        let has_stack = false;
        for row in rows {
            if (row.contains("rw-p") && row.ends_with("[stack]")) { has_stack = true; };
        };
        good = good && has_stack;
        let found_buf = false;
        let buf_perm = "";
        let lo_v = 0;
        let hi_v = 0;
        for e in entries {
            if (e.lo <= buf && buf < e.hi) {
                found_buf = true;
                buf_perm = e.perm;
                lo_v = e.lo;
                hi_v = e.hi;
                break;
            };
        };
        good = good && found_buf && buf_perm == "rw-p"
        && perm_of(entries, lo_v - 1) == "---p" && perm_of(entries, hi_v) == "---p";
        if (!good) {
            let nl = bytes("\n");
            syscall(1, wfd, &nl[0], 1);
            syscall(3, wfd);
            yt.wait(p);
            die("mapping permissions failed: base=" + base as str + " base_perm=" + base_perm
                + " text_perm=" + text_perm + " stack=" + has_stack as str
                + " buf_perm=" + buf_perm + " lo=" + lo_v as str + " hi=" + hi_v as str);
        };
        if (!(base in bases)) { bases += base; };
        let nl = bytes("\n");
        syscall(1, wfd, &nl[0], 1);
        syscall(3, wfd);
        let done = yt.wait(p);
        require(done.code == 0, "mapping probe exit " + done.code as str + ": " + tail(done.err, 500));
    };
    let ras = dec_long(read_or_die("/proc/sys/kernel/randomize_va_space"), "randomize_va_space");
    if (ras != 0) {
        require(len(bases) > 1, "ASLR did not vary executable base across 5 runs");
    };
    println("Passed live stack, data, guard, ASLR and read-only startup checks");
};

def faults() {
    for expr in ["9223372036854775807 + 1", "-9223372036854775807 - 2",
        "3037000500 * 3037000500", "-(-9223372036854775807 - 1)",
        "(-9223372036854775807 - 1) / -1"] {
        put(main, "println(" + expr + ")\n");
        build(["--harden=overflow"]);
        run_cmd([exe], status: -SIGILL);
        if (QEMU != "") {
            build(["--harden=overflow", "--arch=aarch64"]);
            run_cmd([QEMU, exe], status: -SIGTRAP);
        };
    };
    let locals_y = "";
    for i in 0..640 {
        locals_y += "let v" + i as str + " = n + " + i as str + ";\n";
    };
    put(main, "def probe(n: long) -> long {\n" + locals_y
        + "if (n == 0) { v639 } else { 1 + self(n-1) } }\nprintln(probe(1000))\n");
    build(["--harden", "--warnings=none", "-g"]);
    let dis = run_cmd(["objdump", "-d", exe]);
    let found_chk = false;
    let has_call = false;
    for line in yt.lines(dis) {
        if (line.ends_with(" <y_chkstk>")) {
            found_chk = true;
            has_call = line.contains("call");
            break;
        };
    };
    require(found_chk && has_call, "objdump did not show a call to y_chkstk");
    run_cmd([exe], status: -SIGSEGV, stack_kb: 256);
    pe(build(["--harden", "--target=win", "--warnings=none"]));
    require(run_cmd(["objdump", "-p", exe]).contains("rsp = rsp - 0x1410"),
        "PE unwind stack adjustment is missing");
    println("Passed signed overflow, stack exhaustion and PE unwind checks");
};

def debugger() {
    if (yt.which("gdb", yt.env("PATH", "/usr/bin:/bin")) == "") {
        println("Skipped debugger probes (gdb unavailable)");
        return;
    };
    def probe(where: str, change: str, expected: str) {
        let result = run_cmd(["gdb", "-nx", "-batch", "-ex", "set debuginfod enabled off",
            "-ex", "break " + where, "-ex", "run", "-ex", "bt",
            "-ex", "set " + change, "-ex", "continue", exe]);
        require(result.contains("SIGILL") && result.contains(expected),
            "gdb probe " + where + " missing " + expected + ": " + tail(result, 800));
    };
    put(main, "def handle(v: long) -> long {\n    println(v);\n    v\n}\nprintln(handle(42))\n");
    build(["--harden=standard,canary=all", "-g"]);
    probe("handle", "{long}($rbp - 8) = 0", "y_stack_chk_fail");
    build(["--harden=strict", "-g"], NATIVE + "/t26_closures.y");
    probe("*y_cfi_check", "$rax = 0", "y_cfi_trap");
    probe("*y_cfi_check", "$r10 = 1", "y_cfi_trap");
    put(main, "let a: [str] = [];\nfor i in 0..100000 { a += \"hello world \" + i as str; }\n"
        + "println(len(a))\n");
    build(["--harden=strict", "--gc=stress", "-g"]);
    probe("*y_gc_mark", "{long}$rdi = 42", "y_heap_corrupt");
    let result = run_cmd(["gdb", "-nx", "-batch", "-ex", "set debuginfod enabled off",
        "-ex", "break *y_gc_flush_run if $r15 >= 32", "-ex", "run",
        "-ex", "set $cell = $r14 + 16", "-ex", "set {long}$cell = 42",
        "-ex", "finish", "-ex", "p *(long*)$cell", exe]);
    require(result.contains("$1 = 0"), "GC sweep did not clear sentinel: " + tail(result, 800));
    println("Passed canary, closure target, arity, header integrity and GC clearing checks");
};

def runtime() {
    for target in ["linux", "win"] {
        let listing = run_cmd([CC, "--gc=auto", "--emit=asm", "--target=" + target, "--harden=strict",
            NATIVE + "/t389_gc_stress_threads.y"]);
        for hook in ["y_gc_safe_fn", "y_gc_free_fn", "y_gc_chunk_fn", "y_rg_henter", "y_rg_hleave"] {
            require(!listing.contains(hook), target + " listing still names " + hook);
        };
        require(listing.contains("call y_gc_safepoint") && listing.contains("call y_cfi_check"),
            target + " listing lacks a GC safepoint or CFI check");
        if (target == "win") {
            let mark = listing.index_of("y_harden_init:");
            require(mark >= 0, "Windows listing lacks y_harden_init");
            let rest = listing[mark + len("y_harden_init:"):];
            let cut = rest.index_of("call y_win_protect");
            require(cut >= 0, "Windows listing lacks y_win_protect");
            let init = rest[:cut];
            require(init.contains("ywt_name_create"), "Windows hardening init lacks ywt_name_create");
        };
    };
    build(["--harden=strict", "--std=source"], NATIVE + "/t104_struct_readers.y");
    require(bytes(run_cmd([exe])) == bytes_or_die(NATIVE + "/t104_struct_readers.expected"),
        "t104_struct_readers output mismatch");
    for fixture in ["t26_closures", "t389_gc_stress_threads", "t160_threads"] {
        build(["--harden=strict,-no-raw", "--gc=stress"], NATIVE + "/" + fixture + ".y");
        require(bytes(run_cmd([exe])) == bytes_or_die(NATIVE + "/" + fixture + ".expected"),
            fixture + " output mismatch");
    };
    for fixture in ["t26_closures", "t909_obf_bytecode_calls"] {
        build(["--harden=strict,-mdwe", "--ob", "--ob-seed=7"], NATIVE + "/" + fixture + ".y");
        require(bytes(run_cmd([exe])) == bytes_or_die(NATIVE + "/" + fixture + ".expected"),
            fixture + " sealed output mismatch");
    };
    println("Passed closures, threads, GC stress and sealed dispatch");
};

let av = argv();
if (av.length < 2) {
    eprintln("usage: harden.y COMPILER");
    exit(2);
};
let cwd = match env.cwd() { { value: c } => c, { error: _ } => "." };
CC = normalize(av[1]);
NATIVE = normalize(cwd + "/test/y/native");
QEMU = yt.which("qemu-aarch64", yt.env("PATH", "/usr/bin:/bin"));

let core: [long; 2] = [0; 2];
if (syscall(160, 4, &core[0]) != 0) {
    eprintln("cannot disable core dumps");
    exit(1);
};
work = yt.tmp_dir("harden");
main = work + "/main.y";
exe = work + "/prog";
driver();
project();
mappings();
faults();
debugger();
runtime();
yt.cleanup();
