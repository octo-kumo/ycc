// Private arguments may be shared by readers, even through another Y call.
type Pair = value { x: long, y: long }
type Row = value { a: Pair, b: Pair }
def read(r: Row, k: long) -> long { r.a.x * k + r.b.y }
def both(p: Row, q: Row) -> long { read(p, 10) + read(q, 100) }
def total(p: Row) -> long {
    let q = p
    both(p, q) + both(q, q)
}

// Neither a caller nor another parameter should observe private writes.
def change(p: Row, q: Row) -> long { p.a.x++; p.b = p.a; p.b.x + q.a.x }
def replace(p: Row, q: Row) -> long { p = q; p.a.x }
def forward(p: Row) -> long { change(p, p) + p.a.x }
def keep(p: Row) -> () -> long { () => ++p.a.x }
def invoke(f: () -> long) -> long { f() }
def observe(p: Row, f: () -> long) -> long { invoke(f) + p.a.x }
def captured(p: Row) -> void {
    let change = () => { p.a.x = 9; 0 }
    assert observe(p, change) == 2 && p.a.x == 9
}
def swap(p: Pair) -> Pair { { x: p.y, y: p.x } }
def tail(p: Row, q: Row, n: long) -> long {
    if n == 0 { p.a.x } else { self(q, p, n - 1) }
}
def named(p: Row, q: Row, n: long) -> long {
    if n == 0 { p.a.x } else { named(q, p, n - 1) }
}

def check(r: Row, s: Row) -> void {
    assert total(r) == 456
    assert change(r, r) == 5 && replace(r, s) == 9 && forward(r) == 7
    assert tail(r, s, 101) == 9 && named(r, s, 101) == 9
    assert r.a.x == 2 && r.b.y == 4 && s.a.x == 9
    let f = keep(r)
    assert f() == 3 && f() == 4 && r.a.x == 2
    // The previous iteration's result may already occupy swap's destination.
    let t = r.a
    for i in 0..3 { t = swap(t) }
    assert t.x == 3 && t.y == 2
    // A later expression must not change a value already evaluated.
    assert read(r, { r.a.x = 5; 10 }) == 24
    assert read(r: r, k: { r.a.x = 6; 10 }) == 54
    assert read(k: { r.a.x = 7; 10 }, r: r) == 74
}

def indexed(r: Row) -> void {
    let rows = [r]
    let first = rows[0]
    assert change(rows[0], rows[0]) == 5 && rows[0] == r
    assert read(rows[0], { rows[0].a.x = 5; 10 }) == 24
    assert first == r && rows[0].a.x == 5
    let fixed: [Row; 1] = [r]
    let copy = fixed[0]
    copy.b.y++
    assert copy.b.y == 5 && fixed[0] == r
}

let original: Row = { a: { x: 2, y: 3 }, b: { x: 1, y: 4 } }
let other: Row = { a: { x: 9, y: 8 }, b: { x: 7, y: 6 } }
check(original, other)
indexed(original)
captured(original)
// A read-only body can call code that changes a non-private argument.
def bump() -> long { original.a.x++; 0 }
def indirect_change(p: Row) -> long { bump() + p.a.x }
assert indirect_change(original) == 2 && original.a.x == 3
println("ok")
