// expect-error: Result.fold expects success and error callbacks
// expect-error: closure argument 1: expected long, got str
// expect-error: cannot infer the Result error type; annotate the return type
def number() -> Result<long, str> { 1 }
let a = number().fold(n => n)
def size(s: str) -> long { len(s) }
let b = number().fold(size, e => 0)
def bad(b: bool) { if b { fail println("x") } 1 }
