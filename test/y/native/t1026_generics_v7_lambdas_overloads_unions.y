import std.math;
def id<T>(x: T) -> T { x }

// v6bug_001: match-arm lambda must not inherit match subject type
let xs: [i32] = [1 as i32, 2 as i32];
let r1: i32 = match 1 {
    _ => xs.map(y => id(y))[0],
};
println(r1);

// v6bug_002: overload conversion rank beats omitted default args
def pick<T>(x: T, y: float) -> float { y }
def pick<T>(x: T, y: long, z: long = 0) -> long { y + z }
println(id(pick(1, 9)));

// v6bug_003: unannotated lambda param shadowing generic function
def f<T>(x: T) -> T { x }
def apply_fn(cb: ((long) -> long) -> long) -> long { cb((n: long) => n + 10) }
println(apply_fn(f => id(f(5))));

// v6bug_004, v6bug_011, v6bug_012: unannotated lambda param shadowing math
type MSqrt = { sqrt: (long) -> long };
def apply_m(cb: (MSqrt) -> long, m: MSqrt) -> long { cb(m) }
let mval: MSqrt = { sqrt: (n: long) => n + 1 };
let cb_m: (MSqrt) -> long = math => id(math.sqrt(35));
println(apply_m(math => id(math.sqrt(35)), mval), " ", cb_m(mval));

// v6bug_005: union formal with scalar actual under nested id
def wrap<T>(x: T | str) -> T | str { x }
let uv = id(wrap(42));
match uv {
    long n => println(n),
    str s => println(s),
};

// v6bug_008: match subject after previous-line semicolon-less let
let om: long? = some(7)
let r8 = match om {
    some(v) => id(v),
    none => 0,
}
println(r8);

// v6bug_100: deeply nested store bases with nominal type (no exponential blowup)
enum Tag { A }
let a100 = ({ ({ ({ ({ ({ ({ ({ ({ [0] })[0] = 1; [0] })[0] = 1; [0] })[0] = 1; [0] })[0] = 1; [0] })[0] = 1; [0] })[0] = 1; [0] })[0] = 1; [0] });
println(a100[0]);
