// Identical code, different global relocations and saved operands.
// Check the branch after a shared compare and values across nested calls.
type Count = { n: long }
type Pair = { left: Count, right: Count }
let a: Count = { n: 3 }
let b: Count = { n: -1 }

def accumulate(p: Pair, initial: long) -> long {
    let total = initial
    total += p.left.n
    total += p.right.n
    total += p.left.n
    total += p.right.n
    total += p.left.n
    total += p.right.n
    total += p.left.n
    total += p.right.n
    total += p.left.n
    total += p.right.n
    total += p.left.n
    total += p.right.n
    total
}

def checked(p: Pair) -> long {
    let n = 0
    if p.left.n == a.n { n += 1 }
    if p.left.n == b.n { n += 2 }
    if p.left.n == a.n { n += 4 }
    if p.left.n == b.n { n += 8 }
    if p.left.n == a.n { n += 16 }
    if p.left.n == b.n { n += 32 }
    if p.left.n == a.n { n += 64 }
    if p.left.n == b.n { n += 128 }
    n
}

let p: Pair = { left: a, right: b }
let q: Pair = { left: b, right: a }
assert checked(p) == 85 && checked(q) == 170
assert accumulate(p, accumulate(q, 10)) == 34
b.n = 4294967299
assert checked(p) == 85 && checked(q) == 170
assert accumulate(p, accumulate(q, 10)) == 51539607634

// Share a call suffix across early returns and fallthrough, without
// disturbing the first argument or the pending outer call's stack.
let visits = 0
def finish(x: long, y: long) -> long { visits++; x * 13 + y }
def choose(mode: long, x: long) -> long {
    if mode == 0 { return finish(x + 1, 21) }
    if mode == 1 { return finish(x - 2, 21) }
    if mode == 2 { return finish(x * 3, 21) }
    finish(x, 21)
}
assert finish(choose(0, 4), choose(1, 4)) == 1165
assert finish(choose(2, 4), choose(3, 4)) == 2374
assert visits == 6
println("ok")
