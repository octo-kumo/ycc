// Discarding the result must not discard a write or a noalloc callback's I/O.
type Counter = { n: long };
def bump(c: Counter) -> void { c.n++; }
def add(c: Counter) -> void { let alias = c; alias.n += 2; }
def append(xs: [long], ys: [long]) -> void { xs += ys[:]; }

type Visit = (long) noalloc -> void;
def emit(n: long) noalloc -> void { println(n); }
def visit(f: Visit, n: long) noalloc -> void { f(n); }

type Step = (long) pure total -> long;
def apply(f: Step, n: long) pure total -> long { f(n) }
def twice(n: long) -> long { 2 * n }
def local(n: long) pure total -> long {
    let c: Counter = { n: n };
    c.n++;
    c.n
}

let c: Counter = { n: 0 };
bump(c);
add(c);
let xs = [1];
let ys = [2, 3];
append(xs, ys);
let sink: Visit = emit;
visit(sink, 42);
println(c.n, " ", len(xs), " ", apply(twice, local(4)));
