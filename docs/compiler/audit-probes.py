"""Check the architecture audit regressions on Linux in a temporary project.
Run from a built checkout with python3 docs/compiler/audit-probes.py.
Use --probe NAME to select individual checks.
"""
import argparse
import re
import resource
import subprocess
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
CC = ROOT / "ynew"


def compile_y(*args, cwd=ROOT, check=True):
    return subprocess.run([CC, *args], cwd=cwd, capture_output=True, text=True,
                          timeout=60, check=check)


def lifetime(work):
    # Owned string assignment inside a generic loop is reclaimed by own.y in constant memory
    # even when a numeric specialization is called first.
    owned = """def twice<T>(x: T) -> T { x + x }
let x = "hi"
let n = twice(5)
for i in 0..COUNT { x = twice("a") }
println(n, " ", x)
"""
    source = work / "generic_owned.y"
    source.write_text(owned.replace("COUNT", "100000"))
    result = compile_y("check", "--gc=never", "--diagnostics=json", source, check=False)
    assert result.returncode == 0, result
    print("owned generic loop --gc=never check exit 0")
    # Unproved repeated allocations through a generic string specialization must still report Y103
    # regardless of whether a numeric specialization is called before or after it.
    unproved = """def twice<T>(x: T) -> T { x + x }
let m: {str => str} = {}
let start = heap_used()
for i in 0..COUNT { m["k"] = twice("a") }
let used = heap_used() - start
println(len(m), " ", used)
"""
    source = work / "generic.y"
    for marker in ["let start", "println"]:
        for n in [100000, 1000000]:
            source.write_text(unproved.replace("COUNT", str(n)).replace(marker, "let n = twice(5)\n" + marker))
            result = compile_y("check", "--gc=never", "--diagnostics=json", source, check=False)
            assert result.returncode == 1 and "Y103" in result.stderr, result
            print("numeric call before", marker, n, "check exit", result.returncode, "Y103")


def cache(work):
    app = work / "app"
    std = app / "src/y/std"
    std.mkdir(parents=True)
    (app / "y.toml").write_text('[package]\nname = "demo"\nlib = "lib.y"\n[bin]\ndemo = "main.y"\n')
    (app / "main.y").write_text('import demo;\nprintln(demo.foo(1))\n')
    (app / "lib.y").write_text('import std.zlib;\ndef foo(x: long) -> long { zlib.adler32(b"") + x }\n')
    original = (ROOT / "src/y/std/zlib.y").read_text()
    assert original.count("adler: long = 1") == 1
    for phase in ["original", "edited", "clean"]:
        if phase == "clean":
            (app / "build").rename(app / "previous")
        text = original if phase == "original" else original.replace("adler: long = 1", "adler: long = 7")
        (std / "zlib.y").write_text(text)
        build = compile_y("build", "--offline", "--build-plan", "--std=source", ".", cwd=app)
        decision = next(line for line in build.stderr.splitlines() if " cache " in line)
        output = subprocess.check_output([app / "build/demo"], text=True).strip()
        assert "miss" in decision and output == ("2" if phase == "original" else "8"), (decision, output)
        print(phase, decision, "output", output)


def optimizer(work):
    source = work / "ir.y"
    modules = dict(wintgt="target", tags="tags", wiretest="native", optpass="optimize", wir="ir")
    imports = "".join(f'import {name} from "{ROOT}/src/y/{file}.y";\n' for name, file in modules.items())
    source.write_text(imports + """let load = [wir.F_MOV_I_R, 42, wir.R_RAX, 64, 0, 0, 0, 0]
let save = [wir.F_PUSH_R, wir.R_RAX, 64, 0, 0, 0, 0, 0]
let mix = [wir.F_XOR_R_R, wir.R_RCX, 64, wir.R_RAX, 64, 0, 0, 0]
let other = [wir.F_MOV_I_R, 7, wir.R_RCX, 64, 0, 0, 0, 0]
let pop = [wir.F_POP_R, wir.R_RDX, 64, 0, 0, 0, 0, 0]
let ret = [wir.F_RET, 0, 0, 0, 0, 0, 0, 0]
for mode in ["speed", "size"] {
    for next in [mix, other] {
        let body = optpass.optimize(load + save + next + pop + ret, mode)
        // A standalone compact load in size mode has a matching pop into RAX.
        let compact = body[8] == wir.F_POP_R && body[9] == wir.R_RAX
        println(mode, " ", body[0] == wir.F_PUSH_I && !compact)
    }
}
""")
    print("Removed live load (XOR and MOV in each mode)")
    result = compile_y("run", "--gc=auto", source).stdout.strip()
    print(result)
    assert result.splitlines() == ["speed false"] * 2 + ["size false"] * 2


def scaling(work):
    stack = resource.getrlimit(resource.RLIMIT_STACK)
    try:
        resource.setrlimit(resource.RLIMIT_STACK, (8 << 20, stack[1]))
        measure_scaling(work)
    finally:
        resource.setrlimit(resource.RLIMIT_STACK, stack)


def measure_scaling(work):
    source = work / "scale.y"
    for n in [2000, 4000, 8000]:
        defs = ["def f0(x: long) -> long { x }\n"]
        defs += [f"def f{i}(x: long) -> long {{ f{i-1}(x) }}\n" for i in range(1, n)]
        call = f"println(f{n-1}(1))\n"
        locals_y = "def calc(x: long) -> long {\nlet a0 = x\n"
        locals_y += "".join(f"let a{i} = a{i-1} + 1\n" for i in range(1, n))
        locals_y += f"a{n-1}\n}}\nprintln(calc(1))\n"
        for shape, text in [("callee first", "".join(defs) + call),
                            ("caller first", "".join(reversed(defs)) + call), ("locals", locals_y)]:
            source.write_text(text)
            status = compile_y("check", source, check=False).returncode
            assert status == 0, (shape, n, status)
            rows = []
            for _ in range(5):
                result = compile_y("--time", "--warnings=none", source, "-o", work / "binary")
                rows.append(dict(re.findall(r"^  (emit_fns|asm_parts|TOTAL)\s+([\d.]+) ms", result.stderr, re.M)))
            assert set(rows[0]) == {"emit_fns", "asm_parts", "TOTAL"}, rows
            print(shape, n, "8 MiB check exit", status, "compile ms",
                  {k: median(float(row[k]) for row in rows) for k in rows[0]})


def sizes(work):
    out = work / "binary"
    for target, flags in [("x64", []), ("aarch64", ["--arch=aarch64"]),
                          ("wasm", ["--target=web", "--emit=wasm"])]:
        totals = [0, 0]
        larger = 0
        sources = sorted((ROOT / "bench/y").glob("*.y"))
        for source in sources:
            sizes = []
            for i, goal in enumerate(["speed", "size"]):
                compile_y(*flags, "--gc=auto", "--optimize=" + goal, source, "-o", out)
                sizes.append(out.stat().st_size)
                totals[i] += sizes[i]
            larger += sizes[1] > sizes[0]
        assert larger == 0, (target, larger)
        print(target, "speed/size bytes", totals, "larger", larger, "of", len(sources))


def bootstrap(work):
    for path in ("bootstrap/ycc.c", "bootstrap/sources.json"):
        subprocess.run(["git", "ls-files", "--error-unmatch", path], cwd=ROOT, check=True)


if __name__ == "__main__":
    probes = {"lifetime": lifetime, "cache": cache, "stack": scaling, "optimize": optimizer,
              "target-size": sizes, "bootstrap": bootstrap}
    parser = argparse.ArgumentParser()
    parser.add_argument("--probe", action="append", choices=probes)
    opts = parser.parse_args()
    with TemporaryDirectory(prefix="ycc-audit-") as directory:
        for name in opts.probe or probes:
            probes[name](Path(directory))
