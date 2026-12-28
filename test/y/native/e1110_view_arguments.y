// expect-error: view operations use positional arguments
// expect-error: view expects one shape
// expect-error: view dimension: expected long, got bool
// expect-error: view rank exceeds 1024
// expect-error: cannot assign to a view property
// expect-error: wrong number of view sampling arguments
// expect-error: cannot widen an inline view Result; extract its value or error
let xs = range(6)
let a = xs.view(shape: [2, 3])
let b = xs.view()
let c = xs.view([true])
let dims: [long; 1025] = [1; 1025]
let big = xs.view(dims)
let grid = try xs.view([2, 3]) catch _ => { exit(1) }
grid.length += 6
let n = grid.clamped(0)
type Wide = Ok<View[long; 1]> | Err<ShapeError> | str
let r = xs.view([6]) as Wide
