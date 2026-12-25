import std.math;
def id<T>(x: T) -> T { x }

// v5bug_007: semicolon-less let/const followed by newline generic call
let nx = 4
println(id(nx))
const nc: i32 = 5 as i32
println(id(nc))

// v5bug_008: semicolon-less local math shadowing
type MSqrt = { sqrt: (long) -> long };
let math: MSqrt = { sqrt: (n: long) => n + 1 }
println(id(math.sqrt(40)))

// v5bug_009: generic overload sets with defaults
def pick<T>(x: T) -> T { x }
def pick<T>(x: T, y: long = 0) -> T { x }
println(id(pick(4)), " ", id(pick(5, 1)))

// v5bug_010 & v5bug_011: readonly, record, tuple, fixed-array formals
def first_ro<T>(xs: readonly [T]) -> T { xs[0] }
def unbox<T>(b: { v: T }) -> T { b.v }
def snd<A, B>(p: (A, B)) -> B { p.1 }
def first_fix<T>(a: [T; 2]) -> T { a[0] }
let nums = [10, 20];
let fa: [long; 2] = [9, 8];
println(id(first_ro(nums)), " ", id(unbox({ v: 7 })), " ", id(snd((1, 2.5))), " ", id(first_fix(fa)))

// v5bug_012: pattern-shadow generic
def test_pat_shadow() -> long {
    let px = 1;
    let keep = px;
    let (_, px) = (2, 3);
    id(px) + keep - 1
}
println(test_pat_shadow())

// v5bug_013, 014, 015: match-arm, tuple/record, typed-let pattern math
type MMax = { max: (long, long) -> long };
let om: MMax? = some({ max: (a: long, b: long) => a + b });
let rm = match om {
    some(math) => id(math.max(1, 3)),
    none => 0,
};
let (math2, _): (MMax, long) = ({ max: (a: long, b: long) => a + b }, 0);
let { m: math3 } = { m: { max: (a: long, b: long) => a + b } };
println(rm, " ", id(math2.max(2, 5)), " ", id(math3.max(3, 6)))

// v5bug_018: union return without synthetic $arg warning
def choose<T>(flag: bool, x: T) -> T | str { if (flag) { x } else { "no" } }
let uv = id(choose(true, 42));
match uv {
    long n => println(n),
    str s => println(s),
};
