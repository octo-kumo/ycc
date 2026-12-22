"""Reference checks for a seeded set of small, valid Y programs."""

import argparse
import itertools
import operator
import random
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory


MIN_LONG = -(1 << 63)
MAX_LONG = (1 << 63) - 1


def signed(value):
    return (value - MIN_LONG) % (1 << 64) + MIN_LONG


def quotient(a, b):
    magnitude = abs(a) // abs(b)
    return -magnitude if (a < 0) != (b < 0) else magnitude


def program(seed):
    rng = random.Random(seed)
    prelude = """
import math;
let trace = 0;
def visit(tag: long, value: long) -> long { trace = trace * 10 + tag; value };
def value_if(on: bool, value: long) -> long? { if (on) { some(value) } else { none } };
def collections(a: long, b: long, k: long) -> long {
    let xs = [a, b];
    xs.insert(k, 17);
    let m: { str => long } = { "a": xs[0], "b": xs[1] };
    let total = 0;
    for entry in xs { total = total * 3 + entry; };
    (match m["b"] { some(v) => v, none => 0 }) ^ xs[2] ^ total
};
"""
    checks = []
    arithmetic = [
        ("+", operator.add, "add"),
        ("-", operator.sub, "sub"),
        ("*", operator.mul, "mul"),
        ("/", quotient, ""),
        ("%", lambda a, b: a - quotient(a, b) * b, ""),
        ("^", operator.xor, ""),
    ]
    pairs = [(MIN_LONG, -1), (-1, MIN_LONG), (MAX_LONG, 2), (-1, 0), (0, 0)]
    pairs.extend((rng.randint(MIN_LONG, MAX_LONG), rng.randint(MIN_LONG, MAX_LONG)) for _ in range(20))
    for a, b in pairs:
        for symbol, fn, name in arithmetic:
            if symbol in {"/", "%"} and b == 0:
                continue
            result = fn(a, b)
            expected = signed(result)
            checks.append((f"println(({a}) {symbol} ({b}));", str(expected)))
            checks.append((f"trace = 0; println(visit(1, {a}) {symbol} visit(2, {b}), \" \", trace);", f"{expected} 12"))
            if name:
                sat = min(MAX_LONG, max(MIN_LONG, result))
                ok = str(result != sat).lower()
                checks.append((f'println(math.{name}_saturating({a}, {b}), " ", math.{name}_checked({a}, {b}) == none);', f"{sat} {ok}"))
        index = rng.randrange(3)
        collection = [a, b]
        collection.insert(index, 17)
        total = 0
        for entry in collection:
            total = signed(total * 3 + entry)
        checks.append((f"println(collections({a}, {b}, {index}));", str(collection[1] ^ collection[2] ^ total)))
        on = bool(rng.randrange(2))
        literal = str(on).lower()
        checks.append((f"println(match value_if({literal}, {a}) {{ some(v) => v, none => {b} }});", str(a if on else b)))
        checks.append((f'trace = 0; println({literal} && visit(1, 1) == 1, " ", trace);', f"{literal} {int(on)}"))
    return prelude, checks


def run(argv):
    result = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=20)
    if result.returncode != 0:
        raise SystemExit(f"{argv}: exit {result.returncode}\n{(result.stdout + result.stderr).decode(errors='replace')}")
    return result.stdout.decode().splitlines()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--seed", type=int, default=1729)
    args = parser.parse_args()
    compiler = str(args.compiler.resolve())
    host = str(Path(__file__).resolve().parents[1] / "src/web/yhost.js")
    prelude, checks = program(args.seed)
    with TemporaryDirectory(prefix="ycc-semantic-") as directory:
        source = Path(directory) / "oracle.y"
        output = Path(directory) / "oracle"
        source.write_text(prelude + "\n".join(statement for statement, _ in checks) + "\n")
        modes = itertools.product(("native", "web"), ("speed", "size"), ("pack", "source"))
        for target, optimize, std in modes:
            flags = [] if target == "native" else ["--target=web", "--emit=wasm"]
            run([compiler, *flags, "--gc=auto", f"--optimize={optimize}", f"--std={std}", "-o", str(output), str(source)])
            command = [str(output)] if target == "native" else ["node", "--disable-wasm-trap-handler", host, "run", str(output)]
            answers = run(command)
            for index, (answer, check) in enumerate(itertools.zip_longest(answers, checks), 1):
                statement, expected = check if check else ("<extra output>", None)
                if answer != expected:
                    raise SystemExit(f"{target}/{optimize}/{std} seed {args.seed}, case {index}: {statement}\n"
                                     f"expected {expected!r}, got {answer!r}")
            print(f"{target}/{optimize}/{std}: {len(checks)} checks passed (seed {args.seed})")


if __name__ == "__main__":
    main()
