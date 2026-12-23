// Operators a program defines for its own types: which one the operands pick,
// compound assignment that reads its place once, and ordering from '<'.
type Vec = { x: float, y: float };
def (a: Vec) + (b: Vec) { { x: a.x + b.x, y: a.y + b.y } }
def (a: Vec) - (b: Vec) -> Vec { { x: a.x - b.x, y: a.y - b.y } }
def (a: Vec) * (k: float) -> Vec { { x: a.x * k, y: a.y * k } }
def (k: float) * (a: Vec) -> Vec { a * k }
def (a: Vec) * (b: Vec) -> float { a.x * b.x + a.y * b.y }
def -(a: Vec) -> Vec { { x: -a.x, y: -a.y } }
let a: Vec = { x: 1.0, y: 2.0 };
let b: Vec = { x: 3.0, y: 5.0 };
println(a + b, a - b, -a, a * b, a * 2, 2.0 * a, 2 * a);
println((a + b) + (a + b) + a, (a + b) * (a - b));
let c = a; c += b; c -= a; c *= 3.0; println(c, a);
type P = { pos: Vec, n: long };
let p: P = { pos: a, n: 1 }; p.pos += b; p.pos *= 2.0; println(p);
let xs = [a, b]; let n = 0; def next() { n++; n - 1 } xs[next()] += b; println(xs, n);
xs += a; println(len(xs), xs + b);
println(a + { x: 1.0, y: 1.0 });
type Ver = { major: long, minor: long };
def (a: Ver) < (b: Ver) -> bool { a.major < b.major || a.major == b.major && a.minor < b.minor }
let v1: Ver = { major: 1, minor: 2 }; let v2: Ver = { major: 1, minor: 3 };
println(v1 < v2, v1 > v2, v1 <= v2, v1 >= v2, v1 <= v1, v1 >= v1, v1 == v1);
def say(s: str, v: Ver) { print(s); v }
println(say("l", v1) > say("r", v2));
distinct type Meters = long;
def (a: Meters) * (b: Meters) -> long { (a as long) * (b as long) }
println(Meters(3) * Meters(4));
enum Expr { Num { n: long }, Add { l: Expr, r: Expr } }
def (l: Expr) + (r: Expr) -> Expr { Expr.Add { l, r } }
def num(n: long) -> Expr { Expr.Num { n } }
println(num(1) + num(2) + num(3));
let one = Expr.Num { n: 1 }; println(one + one);
println(xs.reduce((s, v) => s + v, a));
type Set = { bits: long };
def (a: Set) | (b: Set) -> Set { { bits: a.bits | b.bits } }
def (a: Set) << (n: long) -> Set { { bits: a.bits << n } }
def ~(a: Set) -> Set { { bits: ~a.bits } }
let s: Set = { bits: 1 }; s |= { bits: 4 }; s <<= 2; println(s, ~s);
def total<T>(xs: [T], zero: T) -> T { let t = zero; for x in xs { t += x } t }
println(total(xs, a), total([1, 2], 0));
type W = { x: long };

let w: W = { x: 1 };
def (w: Set) shl(n: long) -> Set { w << n }
let f = (w: Set) => w.bits;
def id<T>(x: T) -> T { x }
println(id(w).x);
println(f(s.shl(1)), id(a + b).x);
