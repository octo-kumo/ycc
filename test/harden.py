"""Opt-in native hardening checks. Run with make harden-test on Linux x86-64."""
from pathlib import Path
import resource
import shutil
import signal
from struct import unpack_from
import subprocess
import sys
import tempfile

CC = Path(sys.argv[1]).resolve()
NATIVE = Path("test/y/native").resolve()
QEMU = shutil.which("qemu-aarch64")


def run(*cmd, status=0, **options):
    result = subprocess.run(cmd, cwd=work, capture_output=True, timeout=60, **options)
    assert result.returncode == status, (cmd, result.returncode, result.stdout[-500:], result.stderr[-500:])
    return result.stdout if not status else result.stderr


def build(*flags, src="main.y"):
    run(CC, "--gc=auto", *flags, "-o", exe, src)
    return exe.read_bytes()


def word(data, off):
    return unpack_from("<I", data, off)[0]


def elf(data, arm=False, sealed=False):
    assert data[:6] == b"\x7fELF\x02\x01"
    assert unpack_from("<HH", data, 16) == (3, 183 if arm else 62)
    entry, off = unpack_from("<QQ", data, 24)
    size, count = unpack_from("<HH", data, 54)
    headers = [unpack_from("<II6Q", data, off + i * size) for i in range(count)]
    loads = [h for h in headers if h[0] == 1]
    assert [h[1] for h in loads] == [4, 5, 4, 6]
    assert loads[0][3] == 0 and loads[1][3] <= entry < loads[1][3] + loads[1][5]
    assert all(h[2] % h[7] == h[3] % h[7] for h in loads)
    assert not any(h[0] in (2, 3) for h in headers)
    assert any(h[:2] == (0x6474e551, 6) for h in headers)
    note, = [h[2] for h in headers if h[0] == 0x6474e553]
    assert any(h[0] == 4 and h[2] == note for h in headers)
    assert word(data, note + 16) == (0xc0000000 if arm else 0xc0000002)
    assert word(data, note + 24) == (1 if sealed and not arm else 3)
    assert word(data, entry) == (0xd50324df if arm else 0xfa1e0ff3)
    if arm and not sealed:
        assert bytes.fromhex("3f2303d5") in data and bytes.fromhex("bf2303d5") in data


def pe(data):
    hdr = word(data, 60)
    assert data[hdr:hdr+4] == b"PE\0\0"
    count = unpack_from("<H", data, hdr + 6)[0]
    size, flags = unpack_from("<HH", data, hdr + 20)
    opt = hdr + 24
    assert not flags & 1
    assert unpack_from("<H", data, opt + 70)[0] & 0x560 == 0x560
    sections = {}
    for i in range(count):
        p = opt + size + 40 * i
        name = data[p:p+8].rstrip(b"\0")
        flags = word(data, p + 36)
        assert flags & 0xa0000000 != 0xa0000000, name
        sections[name] = (word(data, p + 12), word(data, p + 20), flags)
    assert sections[b".rdata"][2] & 0xe0000000 == 0x40000000
    rva, filepos, _ = sections[b".reloc"]
    assert unpack_from("<II", data, opt + 112 + 5 * 8) == (rva, 8)
    assert unpack_from("<II", data, filepos) == (4096, 8)


def driver():
    main.write_text("def twice(x: long) { x * 2 } println(twice(21))\n")
    assert build() == build("--harden=none")
    assert build("--harden") == build("--harden=standard,zero,-zero")
    assert run(CC, "run", "--harden", main) == b"42\n"
    for flags, error in [
        (["--harden="], b"non-empty"),
        (["--harden=nx,"], b"non-empty"),
        (["--harden=strict,-typo"], b"unknown --harden"),
        (["--harden=strict", "--ob"], b"conflicts"),
        (["--harden=nodump", "--target=win"], b"require Linux"),
        (["--harden", "--target=kernel"], b"hosted"),
        (["--harden", "--target=web"], b"hosted"),
    ]:
        assert error in run(CC, *flags, main, status=1)
    assert b"fork()" in run(CC, "--gc=auto", "--harden", "--target=win",
                            NATIVE / "t160_threads.y", status=1)
    for mode in ("nx", "pie", "clash", "relro", "canary=all", "cet", "cfi", "heap",
                 "zero", "mdwe", "nodump", "overflow", "strict"):
        build("--harden=" + mode)
        assert run(exe) == b"42\n", mode
    for extra in ([], ["--ob", "--ob-seed=7"]):
        pe(build("--target=win", "--harden", *extra))
        for arch in ([], ["--arch=aarch64"]):
            elf(build("--harden", *arch, *extra), bool(arch), bool(extra))
            if not arch or QEMU:
                assert run(*([QEMU] if arch else []), exe) == b"42\n"
    for arch in ([], ["--arch=aarch64"]):
        elf(build("--harden=strict", "--pack", *arch), bool(arch))
        if not arch or QEMU:
            assert run(*([QEMU] if arch else []), exe) == b"42\n"
    print("Passed driver, standalone pack, sealed images, ELF and PE")


def project():
    dep = work / "dep"
    dep.mkdir()
    (dep / "y.toml").write_text('[package]\nname = "dep"\nlib = "lib.y"\n')
    (dep / "lib.y").write_text("def add(n: long) -> long { n + 1 }\n")
    main.write_text("import dep;\nprintln(dep.add(9223372036854775807))\n")
    manifest = work / "y.toml"
    manifest.write_text('[package]\nname = "app"\nharden = "standard,overflow"\n'
                        '[bin]\napp = "main.y"\n[dependencies]\ndep = { path = "dep" }\n')
    app = work / "build/app"
    run(CC, "build", work)
    elf(app.read_bytes())
    run(app, status=-signal.SIGILL)
    run(CC, "build", "--harden=none", work)
    assert run(app) == b"-9223372036854775808\n"
    run(CC, "build", work)
    run(app, status=-signal.SIGILL)
    manifest.unlink()
    print("Passed package policy, overrides and cached dependency arithmetic")


def mappings():
    main.write_text('let b: [byte] = [0; 5000000]; println(ptr_addr(&b[0]));\n'
                    'println(ptr_addr("read only")); readline(); println(len(b));\n')
    assert b"--no-raw" in run(CC, "--harden=strict", "--gc=auto", main, status=1)
    build("--harden=standard,heap", "-g")
    symbols = run("nm", exe).splitlines()
    cookie, = [int(s.split()[0], 16) for s in symbols if s.endswith(b" y_stack_canary")]
    bases = set()
    for _ in range(5):
        with subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            try:
                buf, text = int(child.stdout.readline()), int(child.stdout.readline())
                rows = Path(f"/proc/{child.pid}/maps").read_text().splitlines()
                maps = [(*[int(x, 16) for x in row.split()[0].split("-")], row.split()[1])
                        for row in rows]
                base = next(m[0] for m, row in zip(maps, rows) if row.endswith(str(exe)))
                bases.add(base)

                def perm(addr):
                    return next(p for lo, hi, p in maps if lo <= addr < hi)

                assert perm(base + cookie) == perm(text) == "r--p"
                assert any("rw-p" in row and row.endswith("[stack]") for row in rows)
                lo, hi, flags = next(m for m in maps if m[0] <= buf < m[1])
                assert flags == "rw-p" and perm(lo - 1) == perm(hi) == "---p"
            finally:
                child.communicate(b"\n", timeout=5)
            assert child.returncode == 0
    if int(Path("/proc/sys/kernel/randomize_va_space").read_text()):
        assert len(bases) > 1
    print("Passed live stack, data, guard, ASLR and read-only startup checks")


def faults():
    for expr in ("9223372036854775807 + 1", "-9223372036854775807 - 2",
                 "3037000500 * 3037000500", "-(-9223372036854775807 - 1)",
                 "(-9223372036854775807 - 1) / -1"):
        main.write_text(f"println({expr})\n")
        build("--harden=overflow")
        run(exe, status=-signal.SIGILL)
        if QEMU:
            build("--harden=overflow", "--arch=aarch64")
            run(QEMU, exe, status=-signal.SIGTRAP)
    locals_ = "".join(f"let v{i} = n + {i};\n" for i in range(640))
    main.write_text("def probe(n: long) -> long {\n" + locals_ +
                    "if (n == 0) { v639 } else { 1 + self(n-1) } }\nprintln(probe(1000))\n")
    build("--harden", "--warnings=none", "-g")
    assert b"call" in next(s for s in run("objdump", "-d", exe).splitlines()
                           if s.endswith(b" <y_chkstk>"))
    run(exe, status=-signal.SIGSEGV, preexec_fn=lambda: resource.setrlimit(
        resource.RLIMIT_STACK, (256 * 1024, 256 * 1024)))
    pe(build("--harden", "--target=win", "--warnings=none"))
    assert b"rsp = rsp - 0x1410" in run("objdump", "-p", exe)
    print("Passed signed overflow, stack exhaustion and PE unwind checks")


def debugger():
    if not shutil.which("gdb"):
        print("Skipped debugger probes (gdb unavailable)")
        return

    def probe(where, change, expected):
        result = run("gdb", "-nx", "-batch", "-ex", "set debuginfod enabled off",
                     "-ex", "break " + where, "-ex", "run", "-ex", "bt",
                     "-ex", "set " + change, "-ex", "continue", exe)
        assert b"SIGILL" in result and expected in result, result[-800:]

    main.write_text("def handle(v: long) -> long {\n    println(v);\n    v\n}\nprintln(handle(42))\n")
    build("--harden=standard,canary=all", "-g")
    probe("handle", "{long}($rbp - 8) = 0", b"y_stack_chk_fail")
    build("--harden=strict", "-g", src=NATIVE / "t26_closures.y")
    probe("*y_cfi_check", "$rax = 0", b"y_cfi_trap")
    probe("*y_cfi_check", "$r10 = 1", b"y_cfi_trap")
    main.write_text('let a: [str] = [];\nfor i in 0..100000 { a += "hello world " + i as str; }\n'
                    'println(len(a))\n')
    build("--harden=strict", "--gc=stress", "-g")
    probe("*y_gc_mark", "{long}$rdi = 42", b"y_heap_corrupt")
    # A coalesced free run reserves two words for the header and link.
    # Plant a sentinel in the dead payload and inspect it after sweep.
    result = run("gdb", "-nx", "-batch", "-ex", "set debuginfod enabled off",
                 "-ex", "break *y_gc_flush_run if $r15 >= 32", "-ex", "run",
                 "-ex", "set $cell = $r14 + 16", "-ex", "set {long}$cell = 42",
                 "-ex", "finish", "-ex", "p *(long*)$cell", exe)
    assert b"$1 = 0" in result, result[-800:]
    print("Passed canary, closure target, arity, header integrity and GC clearing checks")


def runtime():
    for target in ("linux", "win"):
        listing = run(CC, "--gc=auto", "--emit=asm", "--target=" + target, "--harden=strict",
                      NATIVE / "t389_gc_stress_threads.y")
        for hook in (b"y_gc_safe_fn", b"y_gc_free_fn", b"y_gc_chunk_fn", b"y_rg_henter", b"y_rg_hleave"):
            assert hook not in listing, (target, hook)
        assert b"call y_gc_safepoint" in listing and b"call y_cfi_check" in listing
        if target == "win":
            init = listing.split(b"y_harden_init:", 1)[1].split(b"call y_win_protect", 1)[0]
            assert b"ywt_name_create" in init
    build("--harden=strict", "--std=source", src=NATIVE / "t104_struct_readers.y")
    assert run(exe) == (NATIVE / "t104_struct_readers.expected").read_bytes()
    for fixture in ("t26_closures", "t389_gc_stress_threads", "t160_threads"):
        build("--harden=strict,-no-raw", "--gc=stress", src=NATIVE / (fixture + ".y"))
        assert run(exe) == (NATIVE / (fixture + ".expected")).read_bytes()
    for fixture in ("t26_closures", "t909_obf_bytecode_calls"):
        build("--harden=strict,-mdwe", "--ob", "--ob-seed=7", src=NATIVE / (fixture + ".y"))
        assert run(exe) == (NATIVE / (fixture + ".expected")).read_bytes()
    print("Passed closures, threads, GC stress and sealed dispatch")


resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    main, exe = work / "main.y", work / "prog"
    driver()
    project()
    mappings()
    faults()
    debugger()
    runtime()
