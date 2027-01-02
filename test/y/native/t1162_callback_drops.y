// A callback for `-> void` may end in a value: it is dropped, as if the last
// statement ended in `;`. A value record is returned through a slot that only a
// caller expecting one provides, so dropping it can't be left to that caller.
type Point = value { x: float, y: float }
type Box = { at: Point, n: long }
type Hooks = { done: () -> void, later?: () -> void }
def (b: Box) get pos() -> Point { b.at }
def (b: Box) set pos(p: Point) -> void { b.at = p }
def run(f: () -> void) -> void { f() }
def each<T>(items: [T], f: (T) -> void) -> void { for x in items { f(x) } }
def maybe(f?: () -> void) -> void { if f != none { f!() } }
def pick(f: () -> void) -> long { f(); 1 }
def pick(f: long) -> long { f }

let zero: Point = { x: 0, y: 0 }
let one: Point = { x: 1, y: 2 }
let shared: Box = { at: zero, n: 0 }
def bump() -> Point { shared.n++; shared.at }
def maker() -> (() -> Point) { shared.n += 100; bump }

def arrows(b: Box) -> void {
    run(() => { b.pos = one })
    assert b.at == one
    run(() => { b.at = zero })
    run(() => { b.n++; b.at })
    run(() => { if b.n == 1 { return b.at } b.n = 50; one })
    run(() => { b.n++; "text" })
    run(b.n == 2 ? () => { b.n++; b.at } : () => { b.n = 60 })
    each([10, 20], x => { b.n += x; b.at })
    maybe(() => { b.n++; b.at })
    maybe()
    assert pick(() => { b.n++; b.at }) == 1
    assert b.at == zero && b.n == 35
}

// A function used elsewhere for its result keeps it.
def values(b: Box) -> void {
    let next = () => { b.n++; b.at }
    run(next)
    run(bump)
    maybe(next)
    assert pick(bump) == 1
    let made: () -> void = maker()
    made()
    made()
    assert next().y == 0 && bump().x == 0
    assert b.n == 3 && shared.n == 105
}

def stored(b: Box) -> void {
    let one_shot: () -> void = () => { b.n++; b.at }
    one_shot()
    let hooks: Hooks = { done: () => { b.n++; b.at }, later: () => { b.n++; b.at } }
    hooks.done()
    hooks.later!()
    hooks.later = some(() => { b.n += 2; b.at })
    hooks.later!()
    let list: [() -> void] = [() => { b.n++; b.at }, bump, () => { b.n++ }]
    list += () => { b.n++; b.at }
    list += [() => { b.n++; b.at }, () => {}]
    for f in list { f() }
    let named: {str => () -> void} = {"a": () => { b.n++; b.at }, "b": () => { b.n++; 7 }}
    named["a"]!()
    named["b"]!()
    assert b.n == 11
}

// Copying an array of functions may drop their results; so does appending one.
def copied(b: Box) -> void {
    let asked = 0
    let add = (x: long, y: long) => { b.n += x * y; b.at }
    let adds = [add, add]
    let source = () => { asked++; adds }
    let list: [(long, long) -> void] = adds[:]
    list += source()
    list = list + adds
    list += adds[1:]
    for f in list { f(1, 2) }
    assert asked == 1 && len(list) == 7 && b.n == 14
    each([1], adds.map(f => (x: long) => f(x, x))[0])
    assert adds[0](0, 0) == zero && len(adds) == 2 && b.n == 15
    let counts = [() => { b.n++; b.n }]
    let plain: [() -> void] = counts[:]
    plain += counts
    for f in plain { f() }
    assert counts[0]() == 18
}

def again(b: Box) -> void {
    let count: (long) -> void = n => { if n > 0 { count(n - 1) } b.n += n; b.at }
    count(3)
    each([2], n => {
        if n > 0 { let p = self(n - 1); b.at.y += p.y + 1 }
        b.n += n
        b.at
    })
    assert b.n == 9 && b.at.y == 3
}

let turn = 0
while turn < 3 {
    shared.n = 0
    for f in [arrows, values, stored, copied, again] { let b: Box = { at: zero, n: 0 }; f(b) }
    turn++
}
println("callbacks ok")
