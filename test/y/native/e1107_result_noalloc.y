// expect-error: returning this error in a new Result
// expect-error: widening this error into a union
def propagate(xs: [long]) noalloc -> Result<void, ShapeError> {
    let v = try xs.view([2]);
}
def f() noalloc -> Result<void, str> {}
def p() noalloc -> Result<void, str | long> { try f(); }
