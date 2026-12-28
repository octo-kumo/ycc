def pick<T>(v: View[T; 2]) -> T { v[1][0] }
def identity<T>(v: View[T; 2]) -> View[T; 2] { v }
def shape<T>(xs: [T]) -> Result<View[T; 2], ShapeError> { xs.view([-1, 3]) }
let xs = range(6)
let a = try xs.view([2, 3]) catch e => { exit(e.code) }
let b: View[long; 2] = try shape(xs) catch e => { exit(e.code) }
println(pick(a), " ", pick(b), " ", identity(b)[1][1])
