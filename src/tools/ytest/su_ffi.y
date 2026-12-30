// The independent C oracles live in test/ffi. Only the *tests* use GCC
// and binutils. Build both Y sides with an empty tool search path.
import fs;
import yc;
import yt;

let dir = "";

def run(args: [str], compiler = false) -> yt.Res {
    let cmd = yt.raw_cmd(args);
    cmd.timeout = 120 * yt.SCALE;
    cmd.merge = true;
    cmd.cwd = yc.ROOT;
    if compiler { cmd.env = ["PATH=/no-external-toolchain"] }
    yt.run(cmd)
}

def build(cc: str, file: str, out: str, flags: [str]) -> bool {
    let r = run([cc, "--no-cache"] + flags + ["-o", out, file], true);
    yt.check("build " + out + " " + join(flags, " "), r.code == 0 && fs.is_file(out), yt.clip(r.out, 400))
}

def gcc(file: str, out: str, flags: [str]) -> bool {
    let r = run(["gcc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-O2", "-pthread", file, "-o", out] + flags);
    yt.check("C ABI oracle " + file, r.code == 0, yt.clip(r.out, 400))
}

def output(label: str, args: [str], expected: str) -> void {
    let r = run(args);
    yt.check(label, r.code == 0 && r.out == expected, "exit " + r.code as str + ": " + yt.clip(r.out, 400))
}

def reject(label: str, src: str, flags: [str], message: str) -> void {
    let file = dir + "/invalid.y";
    yt.write(file, src + "\n");
    let r = run([yc.YCC, "--no-cache"] + flags + [file, "-o", dir + "/bad"], true);
    yt.check(label, r.code == 1 && r.out.contains(message), yt.clip(r.out, 400))
}

def diagnostics() -> void {
    let shared = ["--shared"];
    let lib = "cabi \"identity\" def id(n: long) -> long { n }";
    reject("ordinary Y defs are not C exports", "def f() -> void {}", shared, "requires at least one cabi def");
    reject("reject duplicate symbols", lib + "\ncabi \"identity\" def other() -> void {}", shared, "duplicate cabi symbol");
    reject("reject reserved symbols", "cabi \"y_alloc\" def f() -> void {}", shared, "reserved C symbol");
    reject("protect header typedefs", "cabi \"int64_t\" def f() -> void {}", shared, "reserved C symbol");
    reject("require def after a symbol", "cabi \"broken\" let f = 7", shared,
        "expected 'def name' after the C symbol, got 'let'");
    reject("reject nested exports", "def outer() -> void { cabi \"nested\" def inner() -> void {} }",
        shared, "cabi def must be at the top level");
    reject("reject forged adapter labels", "ndef fake() -> long = \"y_ffi_bind_R\";", [],
        "ndef cannot name a compiler-generated FFI adapter");
    reject("check loader arity", "os_call(\"y_os_ffi_open\", 0)", [], "os_call: 'y_os_ffi_open' requires 3 arguments");
    reject("check release arity", "os_call(\"y_os_ffi_close\", 0, 0, 0)", [], "os_call: 'y_os_ffi_close' requires 2 arguments");
    reject("reject invalid names", "cabi \"not-a-name\" def f() -> void {}", shared, "invalid or reserved");
    reject("require annotations", "cabi \"x\" def f(n) { n }", shared, "cabi requires explicit parameter and return types");
    reject("C exports cannot exit the host", "cabi \"quit\" def f() -> void { exit(1) }", shared, "terminate the host");
    reject("Y threads cannot share the native runtime",
        "cabi \"work\" def f() -> void { let t = spawn { 1 }; println(join t) }", shared, "cannot use Y spawn/fork");
    reject("reject defaults", "cabi \"x\" def f(n: long = 1) -> long { n }", shared,
        "cabi parameters cannot be optional or have defaults");
    reject("no managed pointers in public signatures", "cabi \"x\" def f(s: str) -> str { s }", shared, "invalid cabi signature");
    reject("no Y records by value", "cabi \"x\" def f(x: { v: long }) -> long { x.v }", shared, "invalid cabi signature");
    reject("a host may call an allocating function infinitely often",
        "type Pair = packed { a: long }; cabi \"x\" def f(p: Pair) -> long { p.a }", shared + "--gc=never", "requires a collector");
    let invalid = "invalid C signature for ffi.bind: use fixed-width numbers, bool, raw pointers, packed records or a void result, without effect promises";
    reject("reject managed function signatures",
        "import std.ffi;\ntype F = (str) -> str;\ndef f(s: ffi.Symbol) -> F { ffi.bind<F>(s) }", [], invalid);
    reject("do not assume native promises",
        "import std.ffi;\ntype F = (long) noalloc -> long;\ndef f(s: ffi.Symbol) -> F { ffi.bind<F>(s) }", [], invalid);
    reject("callback checks the closure type",
        "import std.ffi;\ntype F = (i32) -> i32;\ndef cb(x: long) -> long { x }\nlet t = ffi.callback<F>(cb)",
        [], "'callback' arg 0: expected (i32) -> i32, got (long) -> long");
    reject("callback checks arity", "import std.ffi;\ntype F = (long) -> long;\nlet t = ffi.callback<F>(1, 2)",
        [], "'callback' takes 1 args, got 2");
    reject("reject non-function bindings",
        "import std.ffi;\ndef f(s: ffi.Symbol) -> long { ffi.bind<long>(s) }", [], "requires a function type");
    reject("a saved callback cannot keep region storage",
        "import std.ffi;\ntype F = (long) -> long;\nregion { let a = [1; 4]; println(ffi.callback<F>((x: long) => x + a[0])) }",
        [], "outside the region");
    reject("no raw exports", lib, shared + "--no-raw", "forbidden by --no-raw");
    reject("no raw imports", "import std.ffi;\nprintln(ffi.open(\"ignored\"));", ["--no-raw"], "forbidden by --no-raw");
    reject("header requires a library", lib, ["--header=" + dir + "/bad.h"], "requires --shared");
    reject("prevent overwriting source via header alias", lib, shared + ("--header=" + dir + "/./invalid.y"), "different files");
    reject("prevent overwriting image via header alias", lib, shared + ("--header=" + dir + "//bad"), "different files");
    reject("reject unsupported target", lib, shared + "--target=web", "requires --target=linux");
    reject("reject packed shared object", lib, shared + "--pack", "incompatible");
    reject("reject sealed shared object", lib, shared + "--ob", "incompatible")
}

def cross(library: str, client: str, expected: str) -> void {
    let dll = dir + "/lib.dll";
    let exe = dir + "/client.exe";
    let header = dir + "/win.h";
    if build(yc.YCC, library, dll, ["--shared", "--target=win", "-g", "--header=" + header]) {
        let p = run(["objdump", "-p", dll]).out;
        yt.check("PE DLL exports exactly the selected names", p.contains("Export Directory [.edata") &&
            p.contains(" arithmetic\n") && p.contains(" next_value\n") && !p.contains(" helper\n") &&
            !p.contains(" y_ffi_init\n") && p.contains("Base Relocation Directory [.reloc]"), yt.clip(p, 400));
        yt.check("the fixed-width header works on both systems", yt.same_file(header, dir + "/ffi_test.h"), "headers differ")
    }
    if build(yc.YCC, client, exe, ["--target=win"]) {
        let p = run(["objdump", "-p", exe]).out;
        yt.check("Windows imports Unicode loader and release", p.contains("LoadLibraryExW") && p.contains("FreeLibrary"), "");
        let other = dir + "/seed.exe";
        if build(yc.CYCC, client, other, ["--target=win", "--std=source"]) {
            yt.check("C seed / native FFI client parity", yt.same_file(exe, other), "images differ")
        }
    }
    let so = dir + "/libarm.so";
    let bin = dir + "/arm";
    if (build(yc.YCC, library, so, ["--shared", "--arch=aarch64"]) &&
        build(yc.YCC, client, bin, ["--arch=aarch64", "--harden=standard,cfi"])) {
        let p = run(["readelf", "-Wl", bin]).out;
        yt.check("AArch64 uses the target interpreter", p.contains("/lib/ld-linux-aarch64.so.1"), yt.clip(p, 300));
        let sysroot = yt.env("Y_AARCH64_SYSROOT", "");
        if sysroot != "" {
            output("AAPCS64 round trip", ["qemu-aarch64", "-L", sysroot, bin, so, "libc.so.6"], expected)
        }
    }
}

def replace_library(lib: str) -> void {
    // A process holding the old file must retain the original image.
    let original = yt.read(lib);
    let { value: held } = fs.open(lib)
    else { yt.check("open old library", false, lib); return }
    defer held.close();
    let src = dir + "/replacement.y";
    yt.write(src, "type arg0 = packed { value: i64 };\n" +
        "cabi \"second\" def second(x: arg0, y: arg0) -> arg0 { x.value = y.value; x }\n");
    if !build(yc.YCC, src, lib, ["--shared", "--header=" + dir + "/replacement.h"]) { return }
    let saved = match held.read_all() { { value } => from_bytes(value), _ => "" };
    yt.check("replacing a library preserves existing mappings", saved == original && yt.read(lib) != original, lib);
    let host = dir + "/replace.c";
    yt.write(host, "#include \"replacement.h\"\n" +
        "int main(void) { return second((arg0){1}, (arg0){42}).value != 42; }\n");
    if gcc(host, dir + "/replace", ["-L" + dir, "-lfixture", "-Wl,-rpath,$ORIGIN"]) {
        output("header typedefs survive argument name collisions", [dir + "/replace"], "")
    }
}

def native(library: str, client: str, expected: str) -> void {
    let lib = dir + "/libfixture.so";
    let bin = dir + "/client";
    let header = dir + "/ffi_test.h";
    let flags = ["--shared", "--gc=stress", "--header=" + header];
    if !build(yc.YCC, library, lib, flags) { return }
    let syms = run(["nm", "-D", "--defined-only", lib]).out;
    yt.check("dynsym excludes ordinary defs and runtime", syms.contains(" T arithmetic\n") &&
        !syms.contains("helper") && !syms.contains("y_") && len(syms.trim().split("\n")) == 14, syms);
    let segments = run(["readelf", "-Wl", lib]).out;
    let dynamic = run(["readelf", "-Wd", lib]).out;
    yt.check("a pure library needs neither libc nor text relocation", dynamic.contains("[libfixture.so]") &&
        !dynamic.contains("NEEDED") && !dynamic.contains("TEXTREL"), yt.clip(dynamic, 400));
    yt.check("shared image is relocatable, non-executable data, no PT_INTERP",
        segments.contains("DYN") && !segments.contains("INTERP") && segments.contains("GNU_RELRO") &&
        !segments.contains("RWE"), yt.clip(segments, 300));
    if gcc("test/ffi/host.c", dir + "/host", ["-I" + dir, "-L" + dir, "-lfixture", "-Wl,-rpath,$ORIGIN"]) {
        output("C header, aggregates, handles and foreign threads", [dir + "/host"], "C host passed\n")
    }
    let init = dir + "/init.so";
    if (build(yc.YCC, "test/ffi/initialize.y", init, ["--shared", "--gc=stress", "--harden=standard,cfi,heap"]) &&
        gcc("test/ffi/reload.c", dir + "/reload", ["-ldl"])) {
        output("C reload, concurrent first use during a native call", [dir + "/reload", init], "C reload passed\n")
    }
    let other = dir + "/other/libfixture.so";
    fs.make_dir(dir + "/other");
    if build(yc.CYCC, library, other, flags + "--std=source") {
        yt.check("C seed / native shared image parity", yt.same_file(lib, other), "images differ")
    }
    if build(yc.YCC, client, bin, ["--gc=stress", "--harden=standard,cfi,heap"]) {
        output("Y loads Y, qsort callbacks, active close, reload", [bin, lib, "libc.so.6"], expected);
        output("run executes the dynamic image", [yc.YCC, "run", client, "--", lib, "libc.so.6"], expected);
        let r = run([bin, dir + "/missing.so", "libc.so.6"]);
        yt.check("missing library is a typed failure", r.code == 1 && r.out.contains("operation: open") &&
            r.out.contains("missing.so"), r.out)
    }
    let worker = dir + "/worker";
    let plugin = dir + "/worker.so";
    if (gcc("test/ffi/worker.c", plugin, ["-shared", "-fPIC"]) &&
        build(yc.YCC, "test/ffi/worker.y", worker, ["--gc=stress", "--harden=standard,cfi,heap"])) {
        output("rooted callbacks on pthreads, nested calls, slot reuse", [worker, plugin],
            "5376,128,true\n42,true\ncallback is closed\nno free callback slots\n19\n23\n" +
            "-4.000000,12.500000,3.000000,10.000000,1.000000\n");
        let r = run([worker, plugin, "stale"]);
        yt.check("closed bindings never enter unloaded code", r.code == 1 && r.out.contains("ffi: closed library"), r.out);
        let stream = run([worker, plugin, "exit"]);
        yt.check("explicit exit flushes buffered C output", stream.code == 17 && stream.out == "C stream\n", stream.out);
        if build(yc.YCC, "test/ffi/graphics.y", worker, ["--gc=stress", "--harden=standard,cfi,heap"]) {
            output("graphics calls reuse the host loader", [worker, plugin], "42,18\n")
        }
    }
    let file = dir + "/static.y";
    yt.write(file, "import std.ffi;\ntype F = (long) -> long;\n" +
        "if let { value: cb } = ffi.callback<F>((x: long) => x + 1) { println(ptr_addr(cb.address()) != 0); cb.close(); }\n");
    if build(yc.YCC, file, bin, []) {
        output("callback with an inferred Result", [bin], "true\n")
    }
    yt.write(dir + "/other.y", "cabi \"not_transitive\" def id(n: long) -> long { n }\n");
    yt.write(file, "import mod from \"./other.y\";\ncabi \"chosen\" def keep(n: long) -> long { mod.id(n) }\n");
    if build(yc.YCC, file, lib, ["--shared", "--gc=never"]) {
        let exports = run(["nm", "-D", "--defined-only", lib]).out;
        yt.check("only root declarations can publish symbols", exports.contains(" T chosen\n") && !exports.contains("not_transitive"), exports);
        let wrapped = run([yc.YCC, "--pack", lib, "-o", bin], true);
        yt.check("a DSO cannot be wrapped as an executable", wrapped.code == 1 && wrapped.out.contains("ELF64 executable"), wrapped.out)
        replace_library(lib)
    }
    yt.write(file, "import std.ffi;\ndef unused() -> void { ffi.open(\"ignored\"); }\nprintln(42)\n");
    if build(yc.YCC, file, bin, []) {
        let p = run(["readelf", "-Wl", bin]);
        yt.check("unreachable loader keeps static output", p.code == 0 && !p.out.contains("DYNAMIC") && !p.out.contains("INTERP"), p.out)
    }
}

def body() -> void {
    dir = yt.tmp_dir("ffi");
    let library = "test/ffi/library.y";
    let client = "test/pe/ffi.y";
    let expected = yt.read("test/pe/ffi.expected");
    native(library, client, expected);
    cross(library, client, expected);
    diagnostics();
    fs.remove_all(dir);
}

def cases() -> [yt.Case] { [yt.case_of("ffi", "ffi", body)] }

export { cases };
