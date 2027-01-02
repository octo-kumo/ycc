// flags: -Osize
// Both frames repeatedly read a different parameter, across an allocating
// call. Cache the argument word, not the fields of the aliased object.
type Row = { x: long, y: long, z: long, text: str }
type Pair = value { a: long, b: long }
type Report = { a: long, b: long }

// Both the inline result pointer here and the captured environment in
// collect follow the ordinary arguments.
def bump(row: Row) -> Pair {
    row.text = row.text + row.x as str
    row.x += row.y
    return { a: row.x + row.y, b: row.z }
}

def make(n: long) -> (Row, Row) -> Report {
    def collect(first: Row, other: Row) -> Report {
        let before = first.x + first.y + first.z
        let total = bump(other)
        if first.x < 0 { return { a: first.x, b: n } }
        { a: before + total.a + total.b, b: first.x + first.y + first.z + n }
    }
    collect
}

let f = make(100)
let a: Row = { x: 2, y: 3, z: 5, text: "a" }
let b: Row = { x: 7, y: 11, z: 13, text: "b" }
let separate = f(a, b)
assert separate.a == 52 && separate.b == 110 && b.text == "b7"
let aliased = f(a, a)
assert aliased.a == 23 && aliased.b == 113 && a.text == "a2"
a.x = -1
let early = f(a, b)
assert early.a == -1 && early.b == 100 && b.text == "b718"
println("ok")
