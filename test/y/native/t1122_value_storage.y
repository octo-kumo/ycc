// Frame storage, typed literals and container boundaries.
type Pair = value { a: long, b: long }
type Item = value { tag: byte, weight: f32 }

def pair(a: long, b: long) noalloc -> Pair { { a, b } }
def swap(p: Pair) noalloc -> Pair { pair(p.b, p.a) }
def times(p: Pair, n: long) noalloc -> Pair {
    if n <= 0 { return p }
    self(swap(p), n - 1)
}
def keep(p: Pair) -> () -> Pair {
    let q = p;
    () => { q.a++; q }
}
def ok(p: Pair) -> Result<Pair, str> { p }
def opt(p: Pair) -> Pair? { some(p) }
def try_pair(p: Pair) -> Result<Pair, str> { let r = try ok(p); swap(r) }
def make() -> { long => Pair } {
    let m: { long => Pair } = {}
    for i in 0..8 { m[i] = pair(i, i + 1) }
    m
}
let a = pair(1, 2)
let b = swap(a)
let q = a
let before = heap_used()
for i in 0..2000 { q = swap(q) }
let used = heap_used() - before
assert used == 0 && q == a
assert times(b, 3001) == a
let closure = keep(a)
let old = closure()
assert closure() == pair(3, 2) && old == pair(2, 2) && a.a == 1
assert opt(a)! == a
assert try_pair(a).fold(x => x.a, _ => -1) == 2
let m = make()
assert m[4]! == pair(4, 5)
let xs: [Pair] = [a; 3]
xs[0].a++
xs.insert(1, b)
xs *= pair(4, 5)
xs += xs[1:3]
assert xs.length == 7 && xs.shift()! == pair(4, 5)
assert xs.pop()! == b && xs[0].a == 2 && xs[2] == a
let vs: [Item] = [{ tag: 1, weight: 2.5 }]
vs += { tag: 2, weight: 7.5 }
assert vs.pop()!.tag == 2 && vs[0].weight == 2.5
let ps: [Pair; 2] = [a; 2]
assert ps[0].a++ == 1 && ps[0].a == 2 && ps[1] == a
let copy = (x: Pair) => x
assert copy(b) == b && a in [a, b]
println([a, b])
