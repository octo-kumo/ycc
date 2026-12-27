# Working with an Array

Use the shape of the work to choose an operation. Looking for a value should not remove it. Removing the first item is different from removing the last. And growing a nested array by one row is different from adding all the elements of a row.

## Make a sequence of positions

```y,runnable
let positions = range(4)
println(positions)
```

```output
[0, 1, 2, 3]
```

The argument is a count, not the last position. Use `range` when you need to keep or pass the array. Use `for i in 0..4` when only the loop needs the positions.

## Find a value

```y,runnable
let places = ["home", "work", "home"]
println(places.index("home"))
println(places.index("school"))
```

```output
0
-1
```

The first match is at zero. Absence gives -1. Check before using the result as a subscript. If you need only a Boolean, write `"school" in places`. For a condition rather than an exact value, use [find](closures.md).

## Inspect the last item

```y,runnable
let pages = ["intro", "index"]
println(pages.peek() ?? "no pages")
println(pages.length)
```

```output
index
2
```

The result is `index` and the length is still two. `peek` returns an option; unlike `pop`, it does not shorten the array. Try the same calls on `let pages: [str] = []`.

## Work last-in, first-out

```y,runnable
let history: [str] = []
history.push("home")
history.push("settings")
println(history.pop())
println(history.pop())
println(history.pop())
```

```output
settings
home
none
```

The most recent item leaves first. This is a stack. Each successful `pop` removes one item. On the third call there is no item, so the answer is `none`. Do not assume an empty string means the stack was empty: it might be a real entry.

## Work first-in, first-out

```y,runnable
let waiting: [str] = []
waiting.enq("Ada")
waiting.enq("Lin")
println(waiting.deq())
println(waiting)
```

```output
Ada
[Lin]
```

Here Ada arrived first and leaves first. The operations are also called `push` and `shift`. `enq` returns the new length; `deq` returns an option. To put a new arrival at the front instead, use `unshift`. For a queue ordered by **priority** rather than arrival, see [std.collections](std-collections.md).

## Insert between two items

```y,runnable
let stops = ["A", "C"]
stops.insert(1, "B")
println(stops)
```

```output
[A, B, C]
```

The old item at index 1 moves to index 2. Insertion at the length is also valid: there is nothing to move there. Inserting **past** the length would leave a gap and traps. Repeatedly inserting into the middle of a large array can move a great many elements.

## Remove a known span

In the two-argument form of `remove`, the first argument is the starting index and the second is a count.

```y,runnable
let stops = ["A", "B", "C", "D"]
let skipped = stops.remove(1, 2)
println(skipped)
println(stops)
```

```output
[B, C]
[A, D]
```

`remove(i)` returns one element. `remove(i, count)` returns an array, even for count one. Unlike `pop`, both forms require valid positions. A zero count can start at the length. A negative count or a span that extends past the end traps.

## Grow an array of arrays

Check the type of one element of `rows` before reading the two updates.

```y,runnable
let rows = [[1]]
rows += [2, 3]
println(rows)
rows += [[4], [5]]
println(rows)
```

```output
[[1], [2, 3]]
[[1], [2, 3], [4], [5]]
```

The element type is `[long]`. The first right side fits that type, so it adds **one** element. The other side is itself an array of rows, so it adds two elements. The same distinction applies to `+` but the result there is a new array.

## Append an array to itself

```y,runnable
let pattern = [1, 2]
pattern += pattern
println(pattern)
```

```output
[1, 2, 1, 2]
```

The append uses the original length. In a hand-written loop which tests the growing length each turn, you could instead keep adding work forever.

## Flatten one level

```y,runnable
let rows = [[1, 2], [3], [4, 5]]
println(rows.flat())
```

```output
[1, 2, 3, 4, 5]
```

This removes exactly one level of grouping. Now you cannot tell from the output whether the first row ended after 1 or after 2. Keep the original when the boundaries matter.

**Try it.** Start a waiting list with two names. Insert an urgent name at the front. Who leaves next if you call `deq`? Who leaves next if you call `pop` instead? Print the remaining list after each operation.
