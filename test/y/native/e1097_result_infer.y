// expect-error: failure: expected { code: long }, got str
// expect-error: 'fail' requires a Result return type
// expect-error: cannot infer both Result types for 'just_fail'; annotate the return type
// expect-error: cannot infer both Result types for 'recurse'; annotate the return type
// expect-error: ambiguous nested Result; use 'try' or declare the return type
// expect-error: cannot bind a void value to 'a'
// expect-error: catch handler: expected long, got str
// expect-error: wrong callback arity in Result.fold
// expect-error: Result.fold error callback: expected long, got str
type E = {code: long}
def save() -> Result<void, E> {}
def wrong() -> Result<long, E> { fail "no" }
def wrong2() -> long { fail "bad" }
def just_fail() { fail "oops" }
def recurse(x: long) { if x < 0 { fail "bad" } self(x - 1) }
def value() -> Result<long, str> { 42 }
def nested() { if true { fail "oops" } value() }
let a = try save() catch e => println(e.code)
let b = try value() catch e => "wrong"
let c = save().fold((x: long) => x, e => 1)
let d = value().fold(x => x, e => "wrong")
