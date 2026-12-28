// Inline descriptors must survive both a return and a moving array.
type Row = View[long; 1]
type ResultRow = Result<Row, ShapeError>
def row(xs: [long], i: long) -> Row {
    (try xs.view([3, 4]) catch _ => { exit(1) })[i]
}
def maybe(xs: [long]) -> Row? { some(row(xs, 1)) }
def map_rows(xs: [long]) -> {long => Row} {
    let m: {long => Row} = {}
    for i in 0..3 { m[i] = row(xs, i) }
    m
}
def collect(xs: [long]) -> [ResultRow] {
    let a: [ResultRow] = [xs.view([3]), row(xs, 0).view([4])]
    for i in 0..18 { a += row(xs, i % 3).view([4]) }
    a.insert(0, row(xs, 2).view([4]))
    a[2] = xs.view([-2])
    let repeat: [ResultRow; 2] = [row(xs, 0).view([4]); 2]
    a += repeat[1]
    a
}
def propagated(xs: [long]) noalloc { try xs.view([12]) }
let xs = range(12)
let opt = maybe(xs)
let rows = map_rows(xs)
let a = collect(xs)
let sum = 0
for v in a { sum += v.fold(r => r[1], e => -e.code) }
println(sum, " ", propagated(xs).fold(r => r[4], e => -e.code))
println(rows[2]![1], " ", opt![0])
