// Reusing a call site or a record slot must not redirect earlier reads.
// Only the backing array is shared.
type Row = View[long; 1]
type Left = { a: long, row: Row }
type Right = { row: Row, z: long }
def row(xs: [long], i: long) -> Row {
    (try xs.view([3, 4]) catch _ => { exit(1) })[i]
}
let xs = range(12)
let global = row(xs, 0)
def update(r: Left | Right) -> void {
    r.row = row(xs, 2)
    global = row(xs, 1)
}
def loop() -> Row {
    let saved = row(xs, 0)
    for i in 0..3 {
        let tmp = row(xs, i)
        if i == 1 { saved = tmp }
    }
    saved
}
def mismatch(xs: [long]) -> Result<long, ShapeError> {
    let bad = try xs.view([11])
    bad.length
}
let h: Left = { a: 1, row: global }
let k: Right = { z: 2, row: global }
let old = h.row
let prior = global
update(h)
update(k)
println(loop()[0], " ", h.row[0], " ", k.row[0], " ", old[0])
println(global[0], " ", prior[0])
let ar = [row(xs, 0), row(xs, 1), row(xs, 2)]
let grid = try ar.view([3]) catch _ => { exit(1) }
println(grid[2][3])
let bad = mismatch(xs)
println(bad.fold(x => x, e => e.code))

// Each field is fixed before the next expression, including spreads.
type WithIndex = { row: Row, index: long }
type More = { row: Row, index: long, rest: long }
global = row(xs, 0)
let pair: WithIndex = {row: global, index: 7}
def edit() -> long { global = row(xs, 1); pair.row = global; 2 }
let simple: WithIndex = {row: global, index: edit()}
pair.row = row(xs, 0)
let spread: More = {...pair, rest: edit()}
println(simple.row[0], " ", simple.index, " ", spread.row[0], " ", spread.rest, " ", pair.row[0])
