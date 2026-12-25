import std.math;
def id<T>(x: T) -> T { x }

// v3bug_001, 002, 011: block-local shadowing in inferred def, let-lambda, record-lambda
let x = 4.5;
def f1() { let x = 4 as i32; x }
let f2 = () => { let x = 4 as i32; x };
let r = { f: (a: long) => { let x = 4 as i32; x } };
println(id(f1()), " ", id(f2()), " ", id(r.f(1)));

// v3bug_003: named arguments (reordered & overloaded)
def g(a: long, b: str) -> str { b + a as str }
def g(a: str, b: long) -> long { b + len(a) }
println(id(g(b: "hi", a: 7)), " ", id(g(b: 10, a: "xy")));

// v3bug_004: optional ?: and untyped default = params
def optf(a: long, b?: str) -> str { b ?? "none" }
def dflt(a: long, b = 10) -> long { a + b }
println(id(optf(1)), " ", id(optf(1, "ok")), " ", id(dflt(5)), " ", id(dflt(5, 20)));

// v3bug_005: overload ranking with default args
def rank(x: long) -> str { "one" }
def rank(x: long, y: long = 0) -> long { x + y }
println(id(rank(5)), " ", id(rank(5, 6)));

// v3bug_006: local def shadowing top-level def
def sh(v: long) -> long { v + 1 }
def test_sh() -> void {
    def sh(v: long) -> str { "local" }
    println(id(sh(5)));
}
test_sh();
println(id(sh(5)));

// v3bug_007: generic + concrete overload
def pick<T>(v: T) -> T { v }
def pick(v: long) -> str { "num" }
println(id(pick(5)), " ", id(pick("hi")));

// v3bug_008: local function variable with named alias annotation
type Fn = (str) -> str;
def test_alias_fn() -> void {
    let len: Fn = (s: str) => s + "!";
    println(id(len("abc")));
}
test_alias_fn();

// v3bug_009: negative integer literal in math inference
println(id(math.max(2.5, -1)), " ", id(math.clamp(0.5, -1, 1)));

// v3bug_012: chained shadow type aliases
type M1 = { max: (float, float) -> float };
type M2 = M1;
type M3 = M2;
def test_chain() -> void {
    let math: M3 = { max: (a: float, b: float) => a + b };
    println(id(math.max(1.5, 2.5)));
}
test_chain();
