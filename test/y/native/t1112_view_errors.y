// Either Result case may own a descriptor. Don't let the second call
// overwrite the first call's error, including a nested shape Result.
type Row = View[long; 1]
type Res = Result<Row, ShapeError>
def split(n: long, ok: bool) -> Result<Row, Row> {
    let m = try range(n).view([2, -1]) catch _ => { exit(1) }
    if !ok { fail m[0] }
    m[1]
}
def nested(n: long, ok: bool) -> Result<Row, Res> {
    if !ok { fail range(n).view([n]) }
    try range(n).view([n]) catch _ => { exit(1) }
}
def size(r: Result<Row, Res>) -> long {
    r.fold(x => x.length, e => e.fold(x => x.length, e => -e.code))
}
let a = split(10, false)
let b = split(20, true)
let c = split(30, false)
println(a.fold(x => -1, e => e.length), " ", b.fold(x => x[0], e => -1), " ", c.fold(x => -1, e => e.length))
let first = nested(8, false)
let second = nested(12, false)
println(size(first), " ", size(second), " ", size(nested(4, true)))

// An inferred Result with a one-word error uses the inline ABI too.
def choose(v: Row, b: bool) noalloc {
    if !b { fail -47 }
    v
}
let row = try range(2).view([2]) catch _ => { exit(1) }
println(choose(row, true).fold(v => v.length, e => e), " ", choose(row, false).fold(v => v.length, e => e))
