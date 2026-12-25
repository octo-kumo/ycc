// v9 regression tests: untyped lambda generic defs, record spread last-wins & multi-spread,
// readonly generic aliases, record-literal lambda fields, nested explicit type args,
// T | long with i32, top-level let before generic def, guard-expr generic calls,
// record-payload enum fields, union-formal inference, deep alias chain >16, and O(N) escape opassign.

let later = (x: long) => x + 10;
let res_later = later(4);
def later<T>(x: T) -> T { x };

type RO<T> = readonly T;
type Box<T> = { v: T, arr: [T] };
type SmallBox<T> = { v: T };
type Holder = { cb: (long) -> long };
type Acc = { v: long };

type A0 = long; type A1 = A0; type A2 = A1; type A3 = A2; type A4 = A3;
type A5 = A4; type A6 = A5; type A7 = A6; type A8 = A7; type A9 = A8;
type A10 = A9; type A11 = A10; type A12 = A11; type A13 = A12; type A14 = A13;
type A15 = A14; type A16 = A15; type A17 = A16; type A18 = A17; type A19 = A18;

enum Node { Id { v: str }, Bin { op: str, l: long, r: long }, Break };

def id<T>(x: T) -> T { x };
def with_cb<T>(x: long, cb: (long) -> T) -> T { cb(x) };
def tag2<A, B>(x: A, cb: (A) -> B) -> A { let _ = cb(x); x };
def use_holder(h: Holder) -> long { h.cb(9) };
def box<T>(x: T) -> SmallBox<T> { { v: x } };
def pair<A, B>(a: A, b: B) -> { a: A, b: B } { { a: a, b: b } };
def take_u<T>(x: T | long) -> T { x as T };
def pick<T>(x: T | long) -> long { 1 };
def arr_or_str<T>(x: [T] | [str]) -> long { 1 };
def sub_u<T>(x: T | str | bool) -> long { 2 };

// 1. v8bug_001 / 001b: untyped lambda in generic def call
println(id(with_cb(5, x => x + 1)));
println(id(tag2(7, x => x * 2)));

// 2. v8bug_002: record-spread last-wins & multi-spread
let p = { x: "hi", y: 2 };
let q = { x: 3, ...p };
let a = { k: 1, m: "a" };
let b = { m: 99, z: true };
let c = { ...a, ...b };
println(id(q).x);
println(id(c).m);

// 3. v8bug_003: readonly generic aliases in callbacks & spread
let rb: RO<Box<long>> = { v: 10, arr: [1, 2, 3] };
let rc = { ...rb, v: 20 };
let ys = rb.arr.map(x => id(x) + 1);
let r2: readonly Box<long> = { v: 5, arr: [4, 5] };
let zs = r2.arr.map(x => id(x) * 2);
println(id(rc).v);
println(ys[0]);
println(zs[1]);

// 4. v7bug_010: record-literal lambda field
let h: Holder = { cb: x => id(x) + 1 };
println(h.cb(5));
println(use_holder({ cb: x => id(x) * 2 }));

// 5. v7bug_011b: nested explicit type args
let sb = id(box<long>(42));
let sp = id(pair<long, str>(7, "ok"));
println(sb.v);
println(sp.b);

// 6. v7bug_012 / 012b: T | long with i32
let n32: i32 = 7;
println(take_u(n32));
println(pick(n32));

// 7. Top-level let before later generic def
println(res_later);

// 8. Guard-expression generic calls & Node.Bin b.op
let opt: long? = some(5);
let gr = match opt {
    some(x) if id(x) > 3 => id(x) * 2,
    _ => 0
};
let nd: Node = Node.Bin { op: "+", l: 1, r: 2 };
let gs = match nd {
    Node.Bin bn if id(bn.l) > 0 => id(bn.op),
    _ => ""
};
println(gr);
println(gs);

// 9. Union-formal sub-union, compound parametric member, deep alias chain >16
let deep_a: A19 = 5;
let sub_v: long | str = 1;
println(id(deep_a));
println(arr_or_str([1, 2]));
println(sub_u(sub_v));

// 10. v8bug_100: deeply nested block-expr compound-assign (O(N) in escape.y)
let acc: Acc = { v: 0 };
({ ({ ({ ({ ({ ({ ({ ({ ({ ({ ({ ({ ({ ({ ({ ({ acc.v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1; acc }).v += 1;
println(acc.v);
