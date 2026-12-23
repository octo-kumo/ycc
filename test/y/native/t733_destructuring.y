// Several names from one value, a `let` that must match, two loop variables
// and fill.
let (a, b) = (1, "x");
println(a, b);
let { x, y: { z } } = { x: 3, y: { z: 4 } };
println(x, z);
def pair(n: long) { (n, n * 2) }
def f(o: long?) -> long { let some(v) = o else { return -1 }; v + 1 }
println(f(some(4)), f(none));
enum Shape { Circle { r: long }, Rect { w: long, h: long } }
def area(s: Shape) -> long { let Rect { w, h } = s else { return 0 } w * h }
println(area(Shape.Circle { r: 1 }), area(Shape.Rect { w: 3, h: 4 }));
def g(s: Shape) { let Shape.Circle c = s else { return 0 }; c.r }
println(g(Shape.Circle { r: 9 }));
for i in 0..3 { let (p, q) = pair(i); let some(k) = [some(5), none, some(6)][i] else { continue } println(p, q, k) }
let (c, (d, _)) = (1, (2, 3)); println(c, d);
for i, x in ["a", "b"] { println(i, x) }
for k, v in { "one": 1, "two": 2 } { if v == 1 { continue } println(k, "=", v) }
for i, ch in "hey" { if i == 2 { break } println(i, ch) }
let fixed = [7, 8, 9]; for i, x in fixed { fixed[i] = x + i } println(fixed);
let xs = [1, 2, 3]; println(xs.fill(0), xs, [0, 0, 0].fill(i => i * i));
let grid = [[0], [0]].fill(i => [i, i]); grid[0][0] = 9; println(grid);
const (m, n) = pair(4); println(m, n);
def outer() { let (s, t) = pair(5); () => s + t } println(outer()());
def sum(m: {str => long}) { let t = 0; for k, v in m { t += v + k.length } t } println(sum({ "ab": 1, "c": 2 }));
