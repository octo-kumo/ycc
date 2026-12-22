import math;

def sequence(a: long, b = 2, c = 3, d?: long) -> long {
    let last = if (d == none) { 0 } else { d! };
    1000 * a + 100 * b + 10 * c + last
};
let trace = 0;
def mark(n: long) -> long {
    trace = 10 * trace + n;
    n
};
println(sequence(mark(1), d: mark(4), b: mark(5)));
println(trace);
println(sequence(c: 6, a: 9));
// The block's locals must not overwrite an earlier argument's saved value.
println(sequence(8, c: 6, b: { let tmp = 7; tmp }));
println(sequence(1, 2, 3, 4));
println(math.clamp(hi: 7, x: 9, lo: 1));

def combine(n: long, result = 0) -> long {
    if (n == 0) { result } else { self(result: result + n, n: n - 1) }
};
println(combine(n: 10));

def captured(delta: long) -> long {
    let sum = def (a: long, b: long) -> long { a * 10 + b + delta };
    sum(b: mark(7), a: mark(8))
};
println(captured(2));
println(trace);
