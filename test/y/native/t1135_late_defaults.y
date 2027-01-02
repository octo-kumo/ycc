// The JSON prepass numbers source defaults, which disappear from the
// renamed definition. Reusing one of those ids at a late-bound call can
// refer back to the replacement for the call itself.
import std.json;

type Counter = { value: long }
def offset(a = 6) -> long { a }
def (c: Counter) add(n = 7, scale = -2, base = 3) -> long { c.value + n * scale + base }
def read(c: Counter) -> long { c.add() }
let c: Counter = { value: offset() }
assert read(c) == -5
assert c.add(base: 8) == 0
println(json.stringify(c))
