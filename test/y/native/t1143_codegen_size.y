// Repeated typed map operations share a probe body. Evaluate all user
// expressions in the caller, preserving order, snapshot boxes and misses.
let steps = 0
def source(m: {str => float}) -> {str => float} { steps = steps * 10 + 1; m }
def key() -> str { steps = steps * 10 + 2; "x" }
def amount(m: {str => float}) -> long { steps = steps * 10 + 3; m["x"] = 4; 7 }
def read(x: float?) -> float { x ?? -1.0 }
def maps() -> void {
    let m: {str => float} = {}
    m["first"] = 0
    source(m)[key()] = amount(m) as float
    assert steps == 123 && len(m) == 2 && read(m["x"]) == 7
    let prior = m["x"]
    assert read(source(m)[key()]) == 7 && steps == 12312
    m["x"] = -3
    assert read(prior) == 7 && read(m["x"]) == -3 && read(m["absent"]) == -1
    let other: {str => long} = {}
    other["first"] = 2
    other["x"] = 3
    other["x"] = 4
    assert other["x"]! == 4 && read(m["x"]) == -3
}
maps()

type Pair = value { a: long, b: long }
type Cell = { p: Pair }
def pair(a: long, b: long) -> Pair { { a, b } }
def replace(c: Cell) -> Pair { c.p = pair(7, 8); c.p }
def combine(a: Pair, b: Pair) -> Pair { a.b = b.a; b.a = 9; a }
let c: Cell = { p: pair(1, 2) }
let old = c.p
let v = combine(c.p, replace(c))
assert old == pair(1, 2) && v == pair(1, 7) && c.p == pair(7, 8)
let q = combine(pair(2, 3), { a: 4, b: 5 })
assert q == pair(2, 4)
def swap(p: Pair) -> Pair { pair(p.b, p.a) }
def repeat(p: Pair) -> Pair {
    let t = p
    for i in 0..3 { t = swap(t) }
    assert t == pair(p.b, p.a)
    for i in 0..3 { t = { a: t.b, b: t.a } }
    t
}
assert repeat(q) == q

// Keep several snapshots live across nested calls. Inputs sit on both
// sides of rbp; each combine mutates its own pair of copies.
def snapshots(p: Pair) -> Pair {
    let t = swap(p)
    let a = combine(p, t)
    let b = combine(t, p)
    let u = combine(combine(a, b), combine(b, a))
    assert t == b && a == p && u == p
    combine(b, a)
}
assert snapshots(pair(-3000000000, 5000000000)) == pair(5000000000, -3000000000)
def maybe_pair(x: long) -> Pair {
    if x < 0 { return q }
    pair(x, 7)
}
assert maybe_pair(-1) == q && maybe_pair(3) == pair(3, 7)

// Exact widening, sign bits, both operand positions and nested arithmetic.
def f(x: float, y: long, z: float) -> float { (x * (y as float) + z) * ((y as float) + z) }
assert f(1.5, 3, 2.0) == 32.5
assert f(-2, 3, 0) == -18
assert 1.0 / -0.0 < 0.0
let nan = 0.0 / 0.0
assert !(nan == nan) && nan != nan
assert !(nan <= 0.0 || 0.0 > nan || nan >= 0.0 || nan < 0.0)
assert !(nan == 0 || 0 == nan) && (nan != 0 || 0 != nan)
type Point = value { x: float, y: float }
type Object = { pos: Point }
def offset(o: Object, x: float) -> float { x - o.pos.x + o.pos.y }
assert offset({ pos: { x: 1.5, y: 4 } }, 8) == 10.5

enum Kind { First, Second }
def is_first(k: Kind) -> bool { if k == Kind.First { true } else { false } }
assert is_first(Kind.First) && !is_first(Kind.Second)
let found: Kind? = some(Kind.Second)
let missing: Kind? = none
assert none != found && missing == none && (found != none || missing != none)
let large = [4611686018427387904, 4611686018427387904, 4611686018427387904]
assert large[0] == large[2] && large[1] >>> 62 == 1
println("ok")
