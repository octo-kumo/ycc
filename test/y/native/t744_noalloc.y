// Checked `noalloc` promises: direct calls, inferred helpers, function types,
// subtyping, generics, methods, in-place loops, exit/unwrap and contextual name.
import math;

def helper(x: long) -> long { x * 3 + 1 }

def mix(buf: [float], gain: float) noalloc -> void {
    for i in 0..buf.length {
        buf[i] = math.fabs(buf[i]) * gain;
    };
}

def fact(n: long) noalloc -> long {
    if n <= 1 { 1 } else { n * self(n - 1) }
}

def add(a: long, b: long) noalloc { helper(a) + b }

def id<T>(x: T) noalloc -> T { x }

type Box = { n: long };
def (b: Box) bump(d: long) noalloc -> long { b.n += d; b.n }

type Step = (long) noalloc -> long;
def apply(f: Step, x: long) noalloc -> long { f(x) }
def pass_through(f: Step, x: long) noalloc -> long { apply(f, x) }
def sum_with(xs: [long], f: Step) noalloc -> long {
    let total = 0;
    for x in xs { total += f(x); };
    total
}

def use_trap(o: long?) noalloc -> long {
    if o == none { exit(1); };
    unwrap(o)
}

def twice(x: long) noalloc -> long { x * 2 }

let buf = [-1.0, 2.0, -3.0];
mix(buf, 2.0);
println(buf[0], " ", buf[1], " ", buf[2]);
println(fact(5), " ", add(2, 4), " ", id(9));
let bx: Box = { n: 10 };
println(bx.bump(5));

// Explicitly noalloc def, inferred noalloc def, and inline arrow
let f1: Step = twice;
let f2: Step = helper;
let f3: Step = x => x + 10;
println(pass_through(f1, 4), " ", apply(f2, 4), " ", apply(f3, 4));
println(sum_with([1, 2, 3], f1));

// Subtyping: noalloc function value fits ordinary function type
let plain: (long) -> long = f1;
println(plain(7));

// Function type spelling via type(T)
println(type(Step).name, " ", use_trap(some(42)));

// `noalloc` stays a contextual word
let noalloc = 7;
println(noalloc);
