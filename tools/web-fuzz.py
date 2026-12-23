#!/usr/bin/env python3
"""web-fuzz.py [-n COUNT] [-j JOBS] [YCC [SEED...]]: random x86 functions, run
natively and as wasm.

Each seed makes COUNT assembly functions out of the instructions and forms the
encoder takes (flags, branches, loops entered in the middle, calls), adds them
to a scratch copy of src/y, packs that with YCC (./ynew) and runs one program
over them on both targets: 60 states of registers, xmm registers and memory
for each function. The wasm module runs three times, once as it is, once with
-g and once stopped and resumed at every fuel point. A function whose states
hash differently is reported; its code is in the scratch tree, which is kept
then, and `n FN` there prints its states.
"""
import argparse, concurrent.futures, pathlib, random, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
Q = ['rax', 'rcx', 'rdx', 'rbx', 'rsi', 'rdi', 'r8', 'r9', 'r10', 'r11']
D = ['eax', 'ecx', 'edx', 'ebx', 'esi', 'edi', 'r8d', 'r9d', 'r10d', 'r11d']
B = {'rax': 'al', 'rcx': 'cl', 'rdx': 'dl', 'rbx': 'bl'}
CC = ['e', 'ne', 'l', 'ge', 'le', 'g', 'b', 'ae', 'be', 'a', 's', 'ns', 'p', 'np']
ALL = set(CC)
CF = {'b', 'ae', 'be', 'a'}
OF = {'l', 'ge', 'le', 'g'}
IMM = [0, 1, -1, 2, 7, 8, 63, 64, 127, -128, 128, 255, 256, 257, 1023, 65535, 2147483647, -2147483648]
R = random.Random()


class Fn:
    """One function: its lines, and in `ok` the conditions the flags define now."""


    def __init__(s, n):
        s.n = n
        s.out = []
        s.ok = set()
        s.lab = 0
        s.depth = 0

    def e(s, x):
        s.out.append('    ' + x)

    def label(s):
        s.lab += 1
        return f'yfz{s.n}_{s.lab}'

    def q(s):
        return '%' + R.choice(Q)

    def mem(s):
        d = R.choice([0, 8, 16, 24, 32, 40]) - R.choice([0, 0, 0, 24])
        return R.choice([f'{d}(%r12)', f'{d}(%r12,%r13,8)', f'{d}(%r12,%r13)'])

    def flags(s):
        k = R.random()
        a, b = (s.q(), s.q())
        im = '$' + str(R.choice(IMM))
        if k < 0.42:
            op = R.choice(['add', 'sub', 'and', 'or', 'xor', 'cmp', 'test', 'cmp', 'test'])
            f = R.randrange(7)
            if f == 0:
                s.e(f'{op} {im}, {b}')
            elif f == 1:
                s.e(f'cmp {s.mem()}, {b}')
            elif f == 2 and op != 'test':
                s.e(f'{op} {im}, {s.mem()}')
            elif f == 3:
                i, j = (R.randrange(10), R.randrange(10))
                s.e(f"{R.choice(['xor', 'test'])} %{D[i]}, %{D[j]}")
            elif f == 4:
                s.e(f'{op} {b}, {b}')
            elif f == 5:
                s.e(f'{op} {im}, %{R.choice(D)}')
            else:
                s.e(f'{op} {a}, {b}')
            s.ok = set(ALL)
        elif k < 0.54:
            s.e(R.choice(['inc', 'dec']) + ' ' + b)
            s.ok = ALL - CF | s.ok & {'b', 'ae'}
            if 'b' in s.ok:
                s.ok = set(ALL)
        elif k < 0.6:
            s.e('neg ' + b)
            s.ok = set(ALL)
        elif k < 0.74:
            op = R.choice(['shl', 'shr', 'sar'])
            c = R.choice([1, 1, 2, 3, 7, 31, 32, 33, 63])
            s.e(f'{op} ${c}, {b}')
            s.ok = set(ALL) if c == 1 else ALL - OF
        elif k < 0.8:
            op = R.choice(['shl', 'shr', 'sar'])
            t = s.q()
            while t == '%rcx':
                t = s.q()
            s.e(f'{op} %cl, {t}')
            s.ok &= ALL - OF
        elif k < 0.86:
            s.e(f'imul {a}, {b}')
            s.ok = {'b', 'ae'}
        elif k < 0.9:
            c = R.choice([3, 10, -7, 1, 1000003])
            r = R.choice(['%rcx', '%rbx', '%rsi', '%r9'])
            s.e(f'mov ${c}, {r}')
            s.e('cqo')
            s.e(f'idiv {r}')
            s.ok = set()
        else:
            s.e(f'ucomisd %xmm{R.randrange(4)}, %xmm{R.randrange(4)}')
            s.ok = set(ALL)

    def plain(s):
        k = R.random()
        a, b = (s.q(), s.q())
        if k < 0.16:
            s.e(f'mov {a}, {b}')
        elif k < 0.24:
            s.e(f'mov {s.mem()}, {b}')
        elif k < 0.32:
            s.e(f'mov {a}, {s.mem()}')
        elif k < 0.38:
            s.e(f'mov ${R.choice(IMM)}, {b}')
        elif k < 0.48:
            s.e(R.choice([f'lea {R.choice(IMM)}({a}), {b}', f'lea ({a},{s.q()},{R.choice([1, 2, 4, 8])}), {b}', f'lea {R.choice([-8, 5, 1024])}({a},{s.q()},{R.choice([1, 2, 4, 8])}), {b}']))
        elif k < 0.54:
            r = R.choice(list(B))
            s.e(f'movzbq %{B[r]}, {b}')
        elif k < 0.58:
            s.e(f'movzbq {s.mem()}, {b}')
        elif k < 0.62:
            s.e(f'movb %{B[R.choice(list(B))]}, {s.mem()}')
        elif k < 0.67:
            s.e(f'not {b}')
        elif k < 0.73:
            i, j = (R.randrange(10), R.randrange(10))
            s.e(f'movl %{D[i]}, %{D[j]}')
        elif k < 0.76:
            s.e(f'xchg {a}, {s.mem()}')
        elif k < 0.82:
            s.e(f'push {a}')
            s.e(f'pop {b}')
        elif k < 0.92:
            s.e(f"{R.choice(['addsd', 'subsd', 'mulsd', 'divsd'])} %xmm{R.randrange(4)}, %xmm{R.randrange(4)}")
        elif k < 0.94:
            s.e(f'sqrtsd %xmm{R.randrange(4)}, %xmm{R.randrange(4)}')
        elif k < 0.97:
            s.e(f'cvtsi2sd {a}, %xmm{R.randrange(4)}')
        else:
            s.e(f'cvttsd2si %xmm{R.randrange(4)}, {b}')

    def use(s):
        if not s.ok:
            return
        cc = R.choice(sorted(s.ok))
        r = R.choice(list(B))
        s.e(f'set{cc} %{B[r]}')
        if R.random() < 0.6:
            s.e(f'movzbq %{B[r]}, %{r}')

    def skip(s):
        if not s.ok:
            s.flags()
        if not s.ok:
            return
        l = s.label()
        s.e(f'j{R.choice(sorted(s.ok))} {l}')
        was = set(s.ok)
        s.body(R.randrange(1, 4))
        if R.random() < 0.35:
            m = s.label()
            s.e(f'jmp {m}')
            mid = set(s.ok)
            s.out.append(l + ':')
            s.ok = was
            s.body(R.randrange(1, 4))
            s.out.append(m + ':')
            s.ok &= mid
        else:
            s.out.append(l + ':')
            s.ok &= was

    def loop(s):
        if s.depth >= 3:
            return
        s.depth += 1
        s.e('push %r15')
        s.e(f'mov ${R.randrange(1, 5)}, %r15')
        into = R.random() < 0.25
        h, m, x = (s.label(), s.label(), s.label())
        if into:
            if not s.ok:
                s.e('cmp %rax, %rcx')
                s.ok = set(ALL)
            s.e(f'j{R.choice(sorted(s.ok))} {m}')
        was = set(s.ok)
        s.out.append(h + ':')
        s.ok &= ALL - CF
        s.body(R.randrange(1, 4))
        if into:
            s.out.append(m + ':')
            s.ok &= was
        s.body(R.randrange(1, 4))
        if R.random() < 0.3 and s.ok:
            s.e(f'j{R.choice(sorted(s.ok))} {x}')
            left = set(s.ok)
        else:
            left = None
        s.e('dec %r15')
        s.e('jg ' + h if R.random() < 0.5 else 'jne ' + h)
        s.ok = ALL - CF
        s.out.append(x + ':')
        if left is not None:
            s.ok &= left
        s.e('pop %r15')
        s.depth -= 1

    def body(s, n):
        for _ in range(n):
            k = R.random()
            if k < 0.34:
                s.flags()
            elif k < 0.6:
                s.plain()
            elif k < 0.8:
                s.use()
            elif k < 0.9:
                s.skip()
            elif k < 0.96:
                s.loop()
            else:
                s.e(f'call yfz_help{R.randrange(2)}')
                s.ok = set()

SAVE = ['rcx', 'rdx', 'rbx', 'rbp', 'rsi', 'rdi', 'r8', 'r9', 'r10', 'r11', 'r12', 'r13', 'r14', 'r15']


def generate(seed, count):
    R.seed(seed)
    text = ['', 'yfz_help0:', '    add %rax, %rcx', '    xor $5, %rdx', '    ret', 'yfz_help1:', '    push %rbx', '    lea 3(%rax,%rbx,2), %rbx', '    imul %rbx, %rax', '    pop %rbx', '    addsd %xmm1, %xmm0', '    ret']
    for n in range(count):
        f = Fn(n)
        f.body(R.randrange(4, 14))
        text += [f'y_fz_{n}:'] + [f'    push %{r}' for r in SAVE] + [f'    mov {8 * len(SAVE) + 8}(%rsp), %r14', '    lea 200(%r14), %r12', '    mov 80(%r14), %r13']
        text += [f'    mov {8 * i}(%r14), %{r}' for i, r in enumerate(Q)] + [f'    movsd {88 + 8 * i}(%r14), %xmm{i}' for i in range(4)]
        text += f.out
        text += [f'    mov %{r}, {8 * i}(%r14)' for i, r in enumerate(Q)] + [f'    movsd %xmm{i}, {88 + 8 * i}(%r14)' for i in range(4)]
        text += [f'    pop %{r}' for r in reversed(SAVE)] + ['    ret']
    y = ['import math;', 'let st: [long; 64] = [0; 64];', f'let s = {seed * 7919 + 1};', 'def rnd() -> long { s = s ^ (s << 13); s = s ^ (s >>> 7); s = s ^ (s << 17); s }', 'let nice = [0, 1, -1, 2, 255, 256, -128, 4294967295, 4294967296, 2147483647, -2147483648, 9223372036854775807, -9223372036854775807 - 1, 4607182418800017408, -4616189618054758400, 9218868437227405312, 9221120237041090560];', 'def word() -> long { let r = rnd() & 7; if (r < 3) { nice[(rnd() >>> 3) % 17] } else if (r < 5) { (rnd() & 1023) - 512 } else if (r == 5) { math.fbits(((rnd() & 4095) as float) / 16.0 - 100.0) } else { rnd() } }', 'def fill() -> void { for i in 0..64 { st[i] = word() }; st[10] = rnd() & 7; }', 'def hash() -> long { let h = 7; for i in 0..64 { h = h * 1099511628211 ^ st[i] }; h }']
    for n in range(count):
        y.append(f'ndef fz{n}(p: *long) -> long = "y_fz_{n}";')
    for n in range(count):
        y.append(f'def t{n}() -> void {{ let h = 0; for i in 0..60 {{ fill(); fz{n}(&st[0]); h = h * 31 + hash(); if (len(argv()) > 1 && argv()[1] == "{n}") {{ print(i, ":"); for j in 0..64 {{ print(" ", st[j]) }}; println("") }} }}; println("{n} ", h) }}')
    y += [f't{n}();' for n in range(count)]
    return ('\n'.join(text) + '\n', '\n'.join(y) + '\n')


def run(argv, cwd, out=None):
    p = subprocess.run([str(a) for a in argv], cwd=cwd, capture_output=True, timeout=300)
    if p.returncode:
        raise SystemExit(f"web-fuzz: {' '.join(map(str, argv))}: exit {p.returncode}\n{p.stderr.decode(errors='replace')[:2000]}")
    return p.stdout.decode()


def one(job):
    ycc, bare, work, seed, count = job
    tree = pathlib.Path(work) / str(seed)
    shutil.copytree(ROOT / "src/y", tree / "src/y")
    shutil.copytree(ROOT / "src/web", tree / "src/web")
    asm, program = generate(seed, count)
    with open(tree / "src/y/arch/math.s", "a") as f:
        f.write(asm)
    (tree / "fz.y").write_text(program)
    run([bare, "--std-pack", tree / "pack"], tree)
    cc = tree / "ycc"
    cc.write_bytes(pathlib.Path(bare).read_bytes() + (tree / "pack").read_bytes())
    cc.chmod(0o755)
    run([cc, "-o", "n", "fz.y"], tree)
    want = run([tree / "n"], tree).splitlines()
    host = ["node", "--disable-wasm-trap-handler", ROOT / "src/web/yhost.js", "run"]
    bad = []
    for name, cflags, rflags in (("wasm", [], []), ("wasm -g", ["-g"], []), ("wasm, fuel 1", [], ["--fuel=1"])):
        run([cc, "--target=web", "--emit=wasm", *cflags, "-o", "w.wasm", "fz.y"], tree)
        got = run([*host, *rflags, "w.wasm"], tree).splitlines()
        fns = [w.split()[0] for w, g in zip(want, got) if w != g]
        if fns or len(got) != count:
            bad.append(f"{name}: {len(fns)} of {len(got)} differ: {' '.join(fns[:12])}")
    return seed, bad, tree


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("-n", type=int, default=150, help="functions per seed")
    ap.add_argument("-j", type=int, default=3, help="seeds at a time")
    ap.add_argument("ycc", nargs="?", default="./ynew")
    ap.add_argument("seeds", nargs="*", type=int)
    a = ap.parse_args()
    seeds = a.seeds or random.sample(range(1, 10**6), 6)
    ycc = pathlib.Path(a.ycc).resolve()
    work = pathlib.Path(tempfile.mkdtemp(prefix="web-fuzz."))
    failed = False
    try:
        bare = work / "bare"
        run([ycc, "--gc=never", "-o", bare, "src/y/ycc.y"], ROOT)
        with concurrent.futures.ProcessPoolExecutor(a.j) as pool:
            for seed, bad, tree in pool.map(one, [(ycc, bare, work, s, a.n) for s in seeds]):
                print(f"seed {seed}: " + ("; ".join(bad) + f" (kept {tree})" if bad else f"{a.n} functions agree"), flush=True)
                failed = failed or bool(bad)
    except BaseException:
        failed = True
        print(f"web-fuzz: kept {work}", file=sys.stderr)
        raise
    finally:
        if not failed:
            shutil.rmtree(work)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
