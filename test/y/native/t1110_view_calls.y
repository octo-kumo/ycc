// Indirect returns use caller storage too. Nothing else retains these
// backing arrays; stress GC must find them through the captured metadata.
type Row = View[long; 1]
type R = Result<Row, ShapeError>
def row_reader() -> (long) -> R {
    let xs = range(8);
    (n: long) => xs.view([n])
}
def last() -> () -> long {
    let r = row_reader()(8)
    let ok = r as Ok<Row>
    let v = ok.value;
    () => v[7]
}
def pass(r: R) -> R {
    match r {
        Ok<Row> success => success,
        Err<ShapeError> failure => failure
    }
}
def outside(xs: [long]) -> R {
    region { return xs.view([-1]) }
    xs.view([-1])
}
let f = last()
let read = row_reader()
let a = pass(read(8))
let b = pass(read(7))
let c = outside(range(15))
println(f(), " ", (a as Ok<Row>).value[6], " ", (b as Err<ShapeError>).error.code)
println(c.fold(v => v[13], e => -e.code))
