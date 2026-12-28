// Narrowed cases keep their original payload even if the Result is rebound.
type Row = View[long; 1]
let xs = range(3)
let result = xs.view([3])
let ok = result as Ok<Row>
let error = xs.view([-2])
let prev = error as Err<ShapeError>
error = xs.view([3])
result = xs.view([2])
xs[1] = 42
println(prev.error.code, " ", ok.value[1])

def local(a: [long]) -> long {
    let r = a.view([3])
    if let Ok<Row> original = r {
        r = a.view([1])
        return original.value[1]
    }
    return -1
}
println(local(xs))
