// The backing array aliases. A parameter's offset and dimensions do not,
// even if evaluating the next argument or the callee rebinds the source.
type Row = View[long; 1]
type Grid = View[long; 2]
type R = Result<Row, ShapeError>
def grid(xs: [long]) -> Grid { try xs.view([2, -1]) catch _ => { exit(1) } }
let original = grid(range(6))
let current = original
let other = grid(range(6).fill(99))
let source = range(3).view([3])
let replacement = [88; 4]
def change() -> long {
    current = other
    source = replacement.view([4])
    1
}
def read(a: Grid, i: long) -> long { a[i][0] }
def read_result(a: R, i: long) -> long { (a as Ok<Row>).value[i] }
def inside(a: Grid) -> long { change(); a[0][0] }
def restore() -> void { current = original; source = range(3).view([3]) }
println(read(current, change()))
restore()
println(read_result(source, change()))
restore()
println(inside(current))
restore()
println(current.at(change(), 1, -5))
restore()
println(current.clamped(1, change()))
restore()
println(current[change()][1])
restore()
for row in current { change(); println(row[2]) }

// A tail call reuses caller storage, including the reassigned parameter.
// Replacing an argument slot with a frame pointer would lose these rows.
let rows = try range(6).view([3, 2]) catch _ => { exit(1) }
let cell = [0]
def swap(n: long, a: Row, b: Row) noalloc -> Row {
    let tmp = rows[n % 3]
    if n == 0 { return b }
    self(n - 1, tmp, a)
}
def again(n: long, a: R, b: R) noalloc -> R {
    if n == 0 { return b }
    a = cell.view([n])
    self(n - 1, b, a)
}
println(swap(5, original[0], original[1])[0])
let answer = again(23, source, source)
println(answer.fold(x => x.length, e => -e.code))
println(source.fold(x => x.length, e => -e.code))
