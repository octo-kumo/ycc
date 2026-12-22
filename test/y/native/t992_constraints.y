import std.math;
def smaller<T: Ordered>(a: T, b: T) -> T { a < b ? a : b }
def twice<T: Number>(v: T) { v + v }
type Item<T: Integer> = { value: T }
let n: Item<long> = { value: 3 };
println(smaller(5, n.value), " ", smaller("b", "a"), " ", twice(1.5));
let lower: (float, float) -> float = min;
let upper: (long, long) -> long = math.max;
let magnitude: (u64) -> u64 = abs;
println(lower(1.5, -0.5), " ", upper(1, 2), " ", magnitude(3 as u64));
println(math.min(3.5, 2.5), " ", math.abs(-4.5), " ", math.clamp(hi: 1.5, x: 2.5, lo: 0));
type Base = { id: long }
type Extra<T> = { extra: T } extends Base;
let a: Extra<str> = { id: 5, extra: "hi" };
let b: [{ extra: str } extends Base] = [a];
def key<T: Base>(x: T) { x.id }
println(key(a), b[0].extra);
type Tree = { child: Leaf? }
type Leaf = { value: long } extends Tree;
let c: Leaf = { child: none, value: 7 };
println(c.value);
type Named = { name: str }
def show<T: { active: bool } extends Base, Named>(x: T) { x.name }
def identity<T>(x: T) { x }
let x: { active: bool } extends Base, Named = { id: 10, name: "world", active: true };
println(show(x), identity<{ active: bool } extends Base, Named>(x).id);
println([1, 4, 2].reduce(max, 0), " ", [-3, 4].map(abs));
def size(x: long) { x }
def size(x: str) { len(x) }
println(["hi", "yes"].map(size))
