# Functions and Calls

A function names a calculation so that the caller can focus on what the result means. Start with an expression you already understand.

## Turn an expression into a function

```y,runnable
def twice(n) { n * 2 }
println(twice(6))
```

```output
12
```

`n` is a parameter. The call supplies the argument 6. The last expression produces 12 and the call yields that number to `println`. Defining the function alone does not run its body.

## Write the contract down

```y,runnable
def area(width: long, height: long) -> long {
    width * height
}
println(area(3, 4))
```

```output
12
```

The types appear after each parameter and after the arrow for the result. Y can infer many parameter types from defaults, literals in the body or calls. The tail sets an inferred result. Write the contract when callers need it before the body is seen, for ambiguous recursion, or simply to document a boundary.

## Return early

```y,runnable
def postage(pages: long) -> long {
    if pages <= 0 { return 0 }
    10 + pages
}
println(postage(0))
```

```output
0
```

A return skips the rest of the function. Without it, evaluating `0` in a conditional statement would not stop the calculation below. Early returns must agree with the result type.

## Perform an action

```y,runnable
def greet(name: str) -> void {
    println("Hello, ", name)
}
greet("Lee")
```

```output
Hello, Lee
```

`void` promises no result to store. Use a bare `return;` for an early exit from such a function. The semicolon matters before a following expression which could otherwise become the return value.

## Supply a default

```y,runnable
def border(width = 4) { "-".repeat(width) }
println(border())
println(border(2))
```

```output
----
--
```

The first call uses four. The second overrides it. A default makes omission convenient when there is a natural choice.

## Label arguments

```y,runnable
def position(row: long, column: long) {
    f"{row}:{column}"
}
println(position(column: 5, row: 2))
```

```output
2:5
```

Names determine where arguments go, not when they run. Expressions are evaluated in written order. Supply positional arguments first and named ones afterwards. A parameter cannot be supplied twice.

## Distinguish omission from a default

```y,runnable
def title(name: str, subtitle?: str) {
    if let some(s) = subtitle { return name + ": " + s }
    name
}
println(title("Y"))
println(title("Y", subtitle: "Notes"))
```

```output
Y
Y: Notes
```

Here omission is information. An optional parameter is an option inside the function. Put optional parameters last. A parameter written `subtitle: str?` would require the caller to pass an argument, possibly `none`.

## Borrow data without permitting writes

```y,runnable
def total(xs: readonly [long]) -> long {
    let sum = 0
    for x in xs { sum += x }
    sum
}
println(total([2, 3]))
```

```output
5
```

`readonly` prohibits mutation through the parameter and aliases derived from it, including nested data. It does not copy the array or prevent an independent owner from changing it. Use this boundary when a caller should be able to trust that a calculation only reads its input.

## Check how often an expression runs

```y,runnable
def slot() {
    println("looking up the slot")
    0
}
let scores = [4]
scores[slot()] += 1
println(scores)
```

```output
looking up the slot
[5]
```

The message appears once. A compound assignment evaluates its target once, then reads, updates and stores. Writing `scores[slot()] = scores[slot()] + 1` would explicitly call `slot` twice.

## Call the current implementation

```y,runnable
def factorial(n: long) -> long {
    if n <= 1 { return 1 }
    n * self(n - 1)
}
println(factorial(4))
```

```output
24
```

The argument gets smaller until the base case returns one. Each caller still has a multiplication to finish. For large inputs you would run out of integer range very quickly; this example is for tracing calls.

## Make the recursive call the last operation

```y,runnable
def sum_down(n: long, so_far = 0) -> long {
    if n <= 0 { return so_far }
    self(n - 1, so_far + n)
}
println(sum_down(4))
```

```output
10
```

Nothing remains to add after the call. Y can reuse the current frame for a tail `self` call when no cleanup remains pending. The successive totals are 0, 4, 7, 9 and 10. A simple loop is equally good for this calculation.
