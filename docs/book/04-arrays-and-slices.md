# Arrays & Slices

Use an array when position matters and every element has the same type. A row of temperatures is a good example: yesterday's reading and today's both matter, even when they are equal.

## Read a position

```y,runnable
let readings = [15, 18, 17]
println(readings[1])
```

```output
18
```

The first index is zero, not one. An array of length three has no element at index three. Access outside the bounds traps rather than producing a default value.

## Start empty

```y,runnable
let readings: [long] = []
println(readings.length)
```

```output
0
```

There is no first element from which to infer a type. `[long]` tells the compiler what the future elements will be. `len(readings)` is another spelling of the length.

## Append in place

```y,runnable
let readings = [15, 18]
readings += 17
println(readings)
```

```output
[15, 18, 17]
```

There are now three elements. Appending another array with `readings += [16, 19]` would extend this array by two. Use `push` when you need the new length. A growable array keeps spare capacity so not every append has to move all its elements.

## Share an array

```y,runnable
let first = [15, 18]
let second = first
second[0] = 13
println(first[0])
```

```output
13
```

There is only one array. `first` and `second` are two names for it, called aliases. The first reading is now 13 through either name. Growth with `+=` is visible to aliases too.

## Make a longer copy

```y,runnable
let morning = [15, 18]
let day = morning + [17]
println(morning)
println(day)
```

```output
[15, 18]
[15, 18, 17]
```

`+` allocates a new array. It does not update the old one. Repeatedly writing `a = a + x` copies increasingly long prefixes; prefer `a += x` when you actually want a growing buffer.

## Add to the front

```y,runnable
let queue = [2, 3]
queue *= 1
println(queue)
```

```output
[1, 2, 3]
```

On an array this operator prepends one element. For a new array instead, write `1 :: queue`. The left side of `::` is **one** element, even when that element is itself an array.

## Visit elements in order

```y,runnable
let days = ["Mon", "Tue", "Wed"]
for day in days {
    println(day)
}
```

```output
Mon
Tue
Wed
```

There is no index calculation to get wrong. Older code may spell this `foreach (day in days)`. Do not resize the array while walking it. Accumulate into a separate result instead.

## Keep the position too

```y,runnable
for i, day in ["Mon", "Tue", "Wed"] {
    println(i, ": ", day)
}
```

```output
0: Mon
1: Tue
2: Wed
```

The first loop variable is the zero-based index. The second is the element, not another index. On a string, the same loop gives byte offsets and bytes.

## Fix the length

```y,runnable
let corners: [long; 4] = [0; 4]
corners[2] = 7
println(corners)
```

```output
[0, 0, 7, 0]
```

On the left the number is part of the type. On the right it is a repetition count. A fixed length does not make the elements constant. You may write an existing slot, but you cannot grow the array.

## Copy part of an array

```y,runnable
let all = [10, 20, 30, 40]
let pair = all[1:3]
pair[0] = 0
println(all)
println(pair)
```

```output
[10, 20, 30, 40]
[0, 30]
```

The new array contains copies of elements one and two. Its first slot can change without affecting `all`. A read slice clamps its endpoints. `all[:2]` copies the prefix and `all[2:]` copies the suffix. `all[:]` makes a growable copy, even of a fixed array.

## Recognize a shallow copy

```y,runnable
let rows = [[1], [2]]
let other = rows[:]
other[0][0] = 9
println(rows[0][0])
```

```output
9
```

The outer slots are independent, but they contain references to the same inner rows. The answer is 9. Make a copy of each row as well when you need a fully independent grid.

## Replace a span

```y,runnable
let data = [0, 0, 0, 0]
data[1:3] = [7, 8]
println(data)
```

```output
[0, 7, 8, 0]
```

A slice on the left is a write into the original. Both endpoints must be valid and the replacement length must equal the span. Use `insert` or `remove` for a length change.

## Remove without guessing

```y,runnable
let pending = [10, 20]
println(pending.pop() ?? -1)
println(pending)
```

```output
20
[10]
```

`pop` removes the last item. `shift` takes the first. Both return an option because the array might be empty. Try a typed empty array; no slot is read, and the fallback prints. Use `remove(i)` for a known index or `remove(i, n)` for a run of elements.

## Split and join

```y,runnable
let parts = "red,green,blue".split(",")
println(" / ".join(parts))
```

```output
red / green / blue
```

`split` gives an array of strings. `join` inserts its separator **between** elements. Splitting drops one trailing empty item, and splitting empty text produces an empty array. For LF or CRLF lines, use `lines()`. A delimiter split is not a parser for quoted CSV fields.

**Try it.** Compute the sum of a row with an element loop. Then change the row to a slice of itself. Which original readings are still included?
