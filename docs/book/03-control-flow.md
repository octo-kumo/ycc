# Control Flow & Expressions

Normally statements run from top to bottom. A condition can skip a statement. A loop can run it more than once. Neither has to be hidden inside a function.

## Run a block conditionally

```y,runnable
let cups = 0
if cups == 0 {
    println("restock")
}
println("done")
```

```output
restock
done
```

Set `cups` to 1. Only `done` remains: the second print lies outside the braces.

## Pick one of two actions

```y,runnable
let open = false
if open {
    println("come in")
} else {
    println("back at noon")
}
```

```output
back at noon
```

Only the selected block runs. For more than two cases, place `else if` before the final `else`. Conditions are tested in order; put the most specific test first. Do not put a semicolon just before `else`.

## Pick a value

```y,runnable
let minutes = 8
let fare = if minutes < 10 {
    0
} else {
    5
}
println(fare)
```

```output
0
```

The final expression in each block is its value. Both arms produce integers, so `fare` is an integer. The short form is `minutes < 10 ? 0 : 5`. Prefer the longer form when an arm needs intermediate names.

## Discard a value

```y,runnable
let count = 1
if count > 0 {
    count += 1;
}
println(count)
```

```output
2
```

The semicolon **inside** the braces discards the tail value. If you put one after the `0` inside the previous fare example, that arm will no longer provide the number needed by `fare`.

A newline usually separates complete statements. Write `;` between two simple statements on the same line. Use one before a new line starting with `(`, `[` or `-` if it might continue the preceding expression. Braces can end a statement by themselves. Whitespace is not a substitute for a missing operator.

## Test for emptiness

```y,runnable
let nickname = ""
println(nickname || "guest")
```

```output
guest
```

For two strings, `||` returns the first nonempty value or the last operand. `&&` returns the first empty value or the last operand. Neither always produces a Boolean.

Zero, floating zero, NaN, an empty string and `none` count as false in conditions. A present option counts as true even if its payload is zero. Do not test an array or map directly; test its length. For a record, choose the field that actually expresses your condition.

## Avoid unnecessary work

```y,runnable
let n = 0
if n != 0 && 12 / n > 1 {
    println("larger than one")
}
println("finished")
```

```output
finished
```

`&&` skips the right side when the left side is false. Division never happens here. Reversing these tests would remove the protection. `||` skips its right side on success.

## Repeat until a condition changes

```y,runnable
let remaining = 3
while remaining > 0 {
    println(remaining)
    remaining -= 1
}
```

```output
3
2
1
```

The test happens before each turn. Starting at zero prints nothing. Without the subtraction, starting at three would keep the test true forever.

## Repeat a known number of times

```y,runnable
for i in 2..5 {
    println(i)
}
```

```output
2
3
4
```

The three lines are 2, 3 and 4. The upper bound is excluded. This is why `0..n` is useful for a sequence of length `n`: its last valid position is `n - 1`. There is no need to allocate a list of numbers.

## Choose your own step

```y,runnable
for (let i = 6; i > 0; i -= 2) {
    println(i)
}
```

```output
6
4
2
```

The initializer runs once. Y tests `i > 0` before the body and performs the subtraction after each turn. The result is 6, 4, 2. A range loop is simpler for a forward step of one.

## Skip a turn

```y,runnable
for i in 0..5 {
    if i == 2 { continue }
    println(i)
}
```

```output
0
1
3
4
```

`continue` skips the remainder of this turn. The loop still advances, so 3 follows 1.

## Stop a loop

```y,runnable
for i in 0..5 {
    if i == 2 { break }
    println(i)
}
```

```output
0
1
```

Here the last number printed is 1. A `break` leaves the loop itself. Without a name it leaves the innermost loop.

## Leave an outer loop

```y,runnable
for row in 0..3 {
    for col in 0..3 {
        if row == 1 && col == 0 { break row }
        println(row, ":", col)
    }
}
```

```output
0:0
0:1
0:2
```

The first row prints, then the very first position of the next row ends the entire search. Use `continue row` instead to skip to the next row. The target is the iteration name of an enclosing range or collection loop.

## Read a number before or after an update

```y,runnable
let n = 4
let before = n++
println(before)
println(n)
```

```output
4
5
```

A postfix increment yields the previous value, here 4. Prefix `++n` yields the new one. Decrement works the same way. Prefer a separate statement when a reader would have to trace several updates to understand one expression.

**Try it.** Print only the odd numbers below 10. First use a range and skip even numbers, then write the same loop with a step of two. Both should end at 9.
