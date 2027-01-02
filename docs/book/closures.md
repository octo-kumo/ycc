# Closures and Array Pipelines

Sometimes only one small decision varies between two uses of an algorithm. Instead of copying the entire algorithm, pass the decision as a function.

## Store a function

```y,runnable
let square = (x: long) => x * x
println(square(4))
```

```output
16
```

The arrow separates parameters from a body. An expression body returns its value. A standalone arrow may need an annotation because there is no expected input type. The longer `def(x: long) -> long { x * x }` is also a function value.

## Accept a callback

```y,runnable
def apply(n: long, f: (long) -> long) {
    f(n)
}
println(apply(4, x => x + 1))
```

```output
5
```

The type of `f` says it accepts one integer and returns one integer. That supplies the type of `x`. Pass a function itself, not the result of calling it. Calls through a function value take the full parameter list by position, even when the original definition offered defaults.

A callback type of `-> void` wants no result. Whatever the function ends with is dropped, as if its last statement ended in `;`.

```y,runnable
def twice(f: () -> void) -> void { f(); f() }
let total = 0
twice(() => { total += 5; total })
println(total)
```

```output
10
```

An array is shared, so a `[() -> long]` cannot stand in for a `[() -> void]`. A function added through the second name would return nothing to callers of the first. Pass a copy, `tasks[:]`, or append with `+=`; the copied functions drop their results.

## Capture a binding

```y,runnable
let tax = 2
let price = (base: long) => base + tax
tax = 3
println(price(10))
```

```output
13
```

The function remembers the binding of `tax`, not a frozen copy of 2. A function and its captured environment form a **closure**. The binding must already be in scope when the closure is created.

## Keep private state between calls

```y,runnable
def counter() {
    let n = 0;
    () => {
        n += 1
        n
    }
}
let next = counter()
println(next())
println(next())
```

```output
1
2
```

The first call to `counter` creates `n` and returns a function. Each call to `next` changes the same `n`. A second call to `counter()` would create an independent count. In a range loop, each turn also has its own iteration binding.

## Remember a loop position

```y,runnable
let handlers: [() -> long] = []
for i in 0..3 {
    handlers += () => i
}
for f in handlers { println(f()) }
```

```output
0
1
2
```

The first loop builds three functions. None has run when that loop finishes. The second calls them in order. Contrast this with capturing a single counter declared **before** the loop. All the closures would then see its final value.

## Perform one action per element

```y,runnable
let costs = [3, 5, 8]
costs.foreach(x => println(x))
```

```output
3
5
8
```

This callback prints each number. The method does not collect the return values. Use a `for` loop instead when you need `break` or `continue`. Use `map` when you need a value for the next step.

## Transform every element

```y,runnable
let costs = [3, 5, 8]
let doubled = costs.map(x => x * 2)
println(doubled)
```

```output
[6, 10, 16]
```

`map` keeps one result per input in order. The input stays unchanged. A function name can stand in for the arrow: `["a", "b"].map(upper)` produces uppercase strings.

## Keep matching elements

```y,runnable
let costs = [3, 5, 8]
println(costs.filter(x => x < 6))
```

```output
[3, 5]
```

The predicate decides whether to keep the original element. Here only 3 and 5 survive. The result is growable, even when the input length was fixed.

## Find just one

```y,runnable
let costs = [3, 5, 8]
println(costs.find(x => x > 4) ?? -1)
```

```output
5
```

`find` returns the first matching element as an option. Here the answer is 5, not its position 1. Use `index(value)` for the position of a particular value (`-1` on a miss).

## Ask about a whole collection

```y,runnable
let costs: [long] = []
println(costs.all(x => x > 0))
println(costs.some(x => x > 0))
```

```output
true
false
```

An empty array has no counterexample, so `all` is true. It has no matching element either, so `some` is false. Try `[3, 0]`. If a rule requires at least one item **and** all items to pass, check the length separately. Do not confuse the predicate method with the option constructor `some(value)`.

## Combine into one result

```y,runnable
let costs = [3, 5, 8]
let total = costs.reduce((sum, x) => sum + x, 0)
println(total)
```

```output
16
```

The initial value is zero. The callback receives the running result first, then the next cost. The running totals are 3, 8 and 16. Empty input yields the initial value, which also gives the accumulator its type.

## Use the index of the current stage

```y,runnable
let names = ["", "Ada", "Bo"]
let present = names.filter(s => s != "")
println(present.map((s, i) => f"{i}: {s}"))
```

```output
[0: Ada, 1: Bo]
```

The numbering begins at zero for Ada. `map` sees the filtered array, not the positions in `names`. Simple scalar stages may compile into one loop, but that must not change which indices you observe.

## Fill independent rows

```y,runnable
let rows = [[0], [0]]
rows.fill(i => [i, i])
rows[0][0] = 9
println(rows)
```

```output
[[9, 0], [1, 1]]
```

The callback creates a new row each time. Supplying a single reference to `fill` would share one row between every slot. Use `flat()` when you want to remove one level of nesting.

## Sort a copy

```y,runnable
let words = ["fig", "pear", "tea"]
let short_first = words.sorted((a, b) => len(a) - len(b))
println(short_first)
```

```output
[fig, tea, pear]
```

The comparator returns a negative number to put `a` first, zero for a tie, positive to put `b` first. Equal-length words keep their input order. `sort` instead mutates the original. For arbitrary integers, subtraction can overflow; use comparisons or the Boolean ordering function in [std.sort](std-sort.md).
