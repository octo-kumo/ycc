// expect-error: catch handler: expected long, got str
// expect-error: non-exhaustive match: nothing matches { b: long }
// expect-error: catch handler: expected void, got long
type A = { a: long }
type B = { b: long }
def one() -> Result<long, A> { fail {a: 1} }
def two() -> Result<long, A | B> { fail {b: 2} }
def save() -> Result<void, long> { fail 7 }
let bad = try one() catch { A _ => "not a number" }
let missing = try two() catch { A e => e.a }
try save() catch { long n => n }
