// flags: -Osize
// Keep a deep frame's scalar slots and inline results live through
// recursion and an allocation in the innermost frame.
type Pair = value { a: long, b: long }
type Row = { x: long, note: str }
def pair(x: long) -> Pair { { a: x, b: x * 2 } }
def gather(row: Row, depth: long) -> Pair {
    let a = pair(row.x)
    let b = pair(row.x + 1)
    let c = pair(row.x + 2)
    let d = pair(row.x + 3)
    let e = pair(row.x + 4)
    let f = pair(row.x + 5)
    let g = pair(row.x + 6)
    let h = pair(row.x + 7)
    let i = pair(row.x + 8)
    let j = pair(row.x + 9)
    if depth == 0 {
        row.note += row.x as str
        return j
    }
    row.x++
    let next = self(row, depth - 1)
    let sum = a.a + b.a + c.a + d.a + e.a + f.a + g.a + h.a + i.a + j.a
    let twice = a.b + b.b + c.b + d.b + e.b + f.b + g.b + h.b + i.b + j.b
    return { a: sum + next.a, b: twice + next.b }
}
// A shallow caller can keep both argument words across the deep frame.
// The objects can alias, so each field must still be read after the call.
def combine(a: Row, b: Row) -> long {
    let before = a.x + b.x + a.x + b.x + a.x + b.x
    let result = gather(a, 1)
    let after = b.x + a.x + b.x + a.x + b.x + a.x
    before * 1000 + after * 100 + result.a
}
let row: Row = { x: 1, note: "x" }
let got = gather(row, 2)
assert got.a == 132 && got.b == 264
assert row.x == 3 && row.note == "x3"
let other: Row = { x: 7, note: "y" }
assert combine(row, other) == 33388
assert combine(row, row) == 27099
println("ok")
