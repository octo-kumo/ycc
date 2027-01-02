// Whole-word memory predicates must see high bits, including globals,
// fields, stack arguments and expressions evaluated across nested calls.
type Cell = { x: long, y: long }
let high = 4294967296
let steps = 0
def visit(x: long) -> long { steps++; x }
def classify(a: long, b: long, c: Cell) -> long {
    let mask = 0
    if a { mask += 1 }
    if c.x { mask += 2 }
    if c.y == 1 { mask += 4 }
    if a < b { mask += 8 }
    if a >= b { mask += 16 }
    if visit(a) > visit(b) { mask += 32 }
    if visit(a) <= visit(b) { mask += 64 }
    if a == c.x && b == c.y { mask += 128 }
    if high { mask += 256 }
    mask
}
def check(a: long, b: long, expected: long) -> void {
    let before = steps
    let c: Cell = { x: a, y: b }
    assert classify(a, b, c) == expected
    assert steps == before + 4
}
check(0, 1, 460)
check(high, high + 1, 459)
check(1, 1, 471)
check(9223372036854775807, -9223372036854775808, 435)
high = 0
check(-9223372036854775808, 9223372036854775807, 203)

// Short circuit returns the original nonzero operand, not a boolean.
def choose(a: long, b: long) -> long { a || visit(b) }
let before = steps
assert choose(4294967296, 7) == 4294967296 && steps == before
assert choose(0, -7) == -7 && steps == before + 1
println("ok")
