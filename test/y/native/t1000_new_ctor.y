// Inherent constructors (`def new T(...)` / `new T(...)`):
// concrete types, overloads, named/default args, contextual `new` preservation,
// explicit/target/arg generic inference, and immediate method calls.
type Vec = { x: float, y: float };
def new Vec(x: float = 0.0, y: float = 0.0) { { x, y } }
def (v: Vec) sum() -> float { v.x + v.y }

type Box<T> = { value: T };
def new Box<T>(value: T) { { value: value } }
def new Box<T: Number>() { { value: 0 } }
def (b: Box<T>) get() -> T { b.value }

type Pair<T> = { a: T, b: T, less: (T, T) -> bool };
def new Pair<T: Ordered>(a: T, b: T) { { a, b, less: (x: T, y: T) => x < y } }
def new Pair<T>(a: T, b: T, less: (T, T) -> bool) { { a, b, less } }
def (p: Pair<T>) pick() -> T { p.less(p.a, p.b) ? p.a : p.b }

// Contextual `new` still works as a local variable and function name.
def new(x: long) -> long { x + 1 }

let v1 = new Vec(1.0, 2.0);
let v2 = new Vec(y: 4.0);
println(v1.sum(), " ", v2.sum());

let b1 = new Box<long>(42);
let b2: Box<long> = new Box(99);
let b3 = new Box<str>("hi");
println(b1.get(), " ", b2.get(), " ", b3.get());

let p1 = new Pair<long>(7, 3);
let p2 = new Pair(7, 3, (a: long, b: long) => a > b);
println(p1.pick(), " ", p2.pick());

let new_val = new(10);
println(new_val);
