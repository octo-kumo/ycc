// v8 regression test: union-formal overload scoring, shadowed lambda callees,
// callback inference (foreach/all/local/generic-HO/reduce/named/record-field),
// pattern/generic inference (typed union match, match guard, union order, spread),
// and O(1) const_store/base_type on deep mutator & opassign chains.
enum E { A }
type B = { a: [long] };
type Holder = { cb: ((long) -> long) -> long };
type Num = long;
type LS = long | str;

def mk(b: B) -> B { b }
def id<T>(x: T) -> T { x }
def pick<T>(x: T | long) -> LS { 99 }
def pick<T>(x: T, y: long = 0) -> long { 5 }
def tag(x: long) -> str { "L" }
def tag(x: LS) -> str { "U" }
def kind(x: i32) -> str { "i32" }
def kind(x: long) -> str { "long" }
def go(f: (long) -> str) -> str { f(1) }
def apply<A, B>(x: A, f: (A) -> B) -> B { f(x) }
def run_it<T>(f: (T) -> T) -> T { f(7 as T) }
def with_cb(n: long, cb: (long) -> long) -> long { cb(n) }
def take<T>(x: T | str) -> long { 1 }

def test_all() -> void {
    // v7bug_100: deep mutator chain
    let fc = [1].fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1).fill(1);
    println(fc[0]);

    // v7bug_105: deep opassign nested base
    let b: B = { a: [1] };
    mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(mk(b)))))))))))))))))))).a[0] += 41;
    println(b.a[0]);

    // v7bug_001 / 002: union-formal overload scoring
    let n: i32 = 5;
    println(tag(id(pick(n))));
    println(id(pick(n)));

    // v7bug_003: local shadow of top-level def in lambda inference
    let go: ((i32) -> str) -> str = (cb: (i32) -> str) => cb(1 as i32);
    println(go(x => kind(id(x))));

    // v7bug_004 - 007: foreach, all, local fnval callee, generic HO callee
    let xs = [1, 2, 3];
    let s = 0;
    xs.foreach(x => { s += id(x); });
    let ok = xs.all(x => id(x) > 0);
    let f: ((long) -> long) -> long = cb => cb(10);
    let a = f(x => id(x));
    let bv = apply(20, x => id(x));
    let cv = run_it<long>(x => id(x));
    println(s);
    println(ok);
    println(a + bv + cv);

    // v7bug_008 - 013: reduce acc, named-arg lambda, record-field lambda, alias, local let before later generic def
    let r = xs.reduce((acc, x) => id(acc) + id(x), 10);
    let nv = with_cb(5, cb: x => id(x) + 1);
    let h: Holder = { cb: g => g(8) };
    let hv = h.cb(x => id(x) + 2);
    let num: Num = 42;
    let tv = take(num);
    let later = (x: long) => x + 1;
    let lv = later(4);
    println(r);
    println(nv);
    println(hv);
    println(tv);
    println(lv);

    // Generic/pattern inference gaps: typed union match, guard, union order, record spread
    let u: long | bool = 42;
    let ma = match u { long x => id(x), bool _ => 0 };
    let o: long? = some(7);
    let mc = match o { some(x) if x > 0 => id(x), _ => 0 };
    let u2: str | i32 = 42 as i32;
    let mf = take(u2);
    let p = { x: 1, y: 2 };
    let q = id({ ...p, x: 3 });
    println(ma);
    println(mc);
    println(mf);
    println(q.x + q.y);
}

def later<T>(x: T) -> T { x }

test_all();
