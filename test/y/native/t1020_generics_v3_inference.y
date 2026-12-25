import std.math;
def id<T>(x: T) -> T { x }

// v2bug_001: outer-capture lambda parameter shadows outer local
let x = 4.5;
let r = { f: (x: i32) => x };
println(r.f(4 as i32));
println(id(r.f(4 as i32)));

// v2bug_003: numeric promotion for math.max/clamp
println(id(math.max(2.5, 1)));
println(id(math.clamp(0.5, 0, 1)));
println(id(math.max(1 as u64, 2)));
println(id(math.max(1n, 2)));
println(id(math.max(1 as i64, 2 as i32)));

// v2bug_004 & v2bug_005: shadowed math (type alias & inline record)
type M = { max: (float, float) -> float };
def test_shadow_math() -> void {
    let math: M = { max: (a: float, b: float) => a + b };
    println(id(math.max(1.5, 2.5)));
}
def test_inline_math() -> void {
    let math = { max: (a: float, b: float) => a + b };
    println(id(math.max(2.0, 3.0)));
}
test_shadow_math();
test_inline_math();

// v2bug_007: inferred-return def
def my_range(n: long) { [1, 2, n] }
println(id(my_range(3)));

// v2bug_008: overloaded def
def ov(v: long) -> str { "num" }
def ov(v: str) -> long { 42 }
println(id(ov(5)));
println(id(ov("abc")));

// v2bug_009: local def inside another function does not hijack top-level builtin
def unused_helper() -> str {
    def len(s: str) -> str { "hijack" }
    len("a")
}
println(id(len("abc")));
