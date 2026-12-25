// v10 regression tests: nested generic void callbacks with value-returning lambdas,
// record fields named like type params, readonly generic box values, 64-hop alias chain,
// nested T|long with i32, multi-member unions, distinct type into union, and generic aliases.

type Box<T> = { item: T };
type RO<T> = readonly T;
type LB = Box<long>;
type BB = Box<Box<long>>;
type Inner = { v: long };
distinct type DLong = long;

// 64-hop alias chain (65 decls)
type A64 = long;
type A63 = A64; type A62 = A63; type A61 = A62; type A60 = A61;
type A59 = A60; type A58 = A59; type A57 = A58; type A56 = A57;
type A55 = A56; type A54 = A55; type A53 = A54; type A52 = A53;
type A51 = A52; type A50 = A51; type A49 = A50; type A48 = A49;
type A47 = A48; type A46 = A47; type A45 = A46; type A44 = A45;
type A43 = A44; type A42 = A43; type A41 = A42; type A40 = A41;
type A39 = A40; type A38 = A39; type A37 = A38; type A36 = A37;
type A35 = A36; type A34 = A35; type A33 = A34; type A32 = A33;
type A31 = A32; type A30 = A31; type A29 = A30; type A28 = A29;
type A27 = A28; type A26 = A27; type A25 = A26; type A24 = A25;
type A23 = A24; type A22 = A23; type A21 = A22; type A20 = A21;
type A19 = A20; type A18 = A19; type A17 = A18; type A16 = A17;
type A15 = A16; type A14 = A15; type A13 = A14; type A12 = A13;
type A11 = A12; type A10 = A11; type A9 = A10;  type A8 = A9;
type A7 = A8;   type A6 = A7;   type A5 = A6;   type A4 = A5;
type A3 = A4;   type A2 = A3;   type A1 = A2;   type A0 = A1;

def id<T>(x: T) -> T { x };

def with_cb<T>(x: T, cb: (T) -> void) -> T {
    cb(x);
    x
};

def mk_field_t<T>(x: T) -> { T: T } { { T: x } };
def mk_field_tu<T, U>(x: T, y: U) -> { T: T, v: U } { { T: x, v: y } };

def wrap_u<T>(x: T | long) -> T | long { x };
def wrap_us<T>(x: T | str) -> T | str { x };
def wrap_chain<T>(x: T | str) -> T | str { x };
def take_lb(b: LB) -> long { b.item };
def take_bb(b: BB) -> long { b.item.item };
def box<T>(x: T) -> Box<T> { { item: x } };

// 1. v9bug_001*: nested generic call with value-returning untyped lambda for void callback
let r1 = id(with_cb(5, y => y + 1));
let r1b = id(with_cb("b", y => 99));
println(f"cb:{r1}:{r1b}");

// 2. v9bug_002*: record field named like type parameter T
let r2 = id(mk_field_t<long>(1));
let r2b = id(mk_field_tu<long, str>(4, "z"));
println(f"rec:{r2.T}:{r2b.T}:{r2b.v}");

// 3. v9bug_003*: whole readonly Box<long> and readonly RO<Box<long>>
let b1: readonly Box<long> = { item: 8 };
let b2: readonly RO<Box<long>> = { item: 9 };
let r3 = id(b1);
let r3b = id(b2);
println(f"ro:{r3.item}:{r3b.item}");

// 4. v9bug_004: 64-hop alias chain
let a0: A0 = 8;
let r4 = wrap_chain(a0);
println(f"chain:{r4}");

// 5. v9bug_006: nested id(wrap_u(n)) with i32
let n: i32 = 5;
let r6 = id(wrap_u(n));
println(f"u1:{r6}");

// 6. v9bug_007 / 008 / 008b: multi-member unions & distinct type
let u7: i32 | str = 1 as i32;
let r7 = wrap_u(u7);
let d8: DLong = 7 as DLong;
let r8 = wrap_u(d8);
let u8b: long | i32 | bool = 2 as i32;
let r8b = wrap_us(u8b);
println(f"unions:{r7}:{r8}:{r8b}");

// 7. v9bug_010 / 010c / 010d / 010e / 010f / 015
let r10 = id(box(3));
let lb: LB = { item: 5 };
let bb: BB = { item: { item: 6 } };
let r10c = id(take_lb(lb));
let r10d = id(take_bb(bb));
let xs: readonly [Inner] = [{ v: 7 }];
let r10e = id(xs[0]);
let b15 = box<long>(42);
let r15 = id(b15);
println(f"alias:{r10.item}:{r10c}:{r10d}:{r10e.v}:{r15.item}");
