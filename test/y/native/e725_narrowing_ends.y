// What a test proved ends where the variable may have been written.
// expect-error: 15:87: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 17:29: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 18:53: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 19:61: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 20:73: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 21:73: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 22:67: error: '+' left operand: expected long, got long | str; use 'as' or 'to' to narrow a union
// expect-error: 23:18: error: pattern type { c: long } can never match { a: long } | { b: str }
// expect-error: 24:27: error: cannot match a record pattern against { a: long } | { b: str }?; check that it is there first (`x && x is T`)
// expect-error: 25:45: error: cannot modify through readonly view
// expect-error: 27:45: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
// expect-error: 28:54: error: member { b: str } of { a: long } | { b: str } has no field 'a' (match the member first)
type A = { a: long }; type B = { b: str }; type U = A | B; type C = { c: long };
def f1(x: U) -> long { let set = () => { x = { b: "" }; }; if x is A { set(); return x.a } 0 }
let g: U = { a: 1 }; def set() -> void { g = { b: "" }; }
if g is A { set(); println(g.a); }
def f2(x: U) -> void { if x is A { defer { println(x.a); }; x = { b: "" }; } }
def f3(x: U) -> void { if x is A { for i in 0..2 { println(x.a); x = { b: "" }; } } }
def f4(x: U) -> long { if x is A && ({ x = { b: "" }; true }) { return x.a } 0 }
def f5(x: U) -> long { if !(x is A) { return 0 } def early() -> long { x.a } early() }
def f6(n: long | str) -> long { let p = &n; if n is long { return n + 1 } 0 }
def f7(x: U) { x is C }
def f8(x: U?) -> bool { x is A }
def f9(x: readonly U) -> void { if x is A { x.a = 3; } }
let cfg: U = { a: 1 }; cfg = { b: "" };
def f10() -> long { if cfg is A { return cfg.a } 0 }
def f11(x: U) -> void { spawn { if x is A { println(x.a) } } x = { b: "" }; }
