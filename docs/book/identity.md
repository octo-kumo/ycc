# Identity, Equality and Copies

Suppose two names print the same data. Do they denote one object, or two independent objects that happen to agree? Which test answers that question depends on the type.

## Compare arrays by their elements

```y,runnable
let measured = [3, 5]
let expected = [3, 5]
println(measured == expected)
expected[0] = 4
println(measured == expected)
```

```output
true
false
```

The first answer is true. The second is false. These are two arrays, and `==` tests their lengths and corresponding elements. It does not ask whether updates through one name will affect the other.

## Compare ordinary records by identity

```y,runnable
let first = { n: 1 }
let other = { n: 1 }
let alias = first
println(first == other)
println(first == alias)
```

```output
false
true
```

Each literal creates a record. They have the same fields and values but not the same identity. The binding `alias` names the original object. Compare `first.n == other.n` if the field is what matters. Two independent maps likewise compare unequal even when their entries agree.

[Value records](05-records-and-maps.md) compare corresponding fields instead, recursively. This is not a comparison of raw bytes: floating-point `-0.0` and `0.0` compare equal, and NaN compares unequal even to itself.

## Follow equality down one level

```y,runnable
let a = { n: 1 }
let b = { n: 1 }
println([a] == [b])
println([a] == [a])
```

```output
false
true
```

Arrays compare their elements by the elements' own rules. Here both arrays have one element, so each answer depends on a record comparison. Try replacing the records with one-element arrays. Inner arrays compare by content too.

## Copy only the container

```y,runnable
let original = [{ n: 1 }]
let copy = original[:]
copy[0].n = 2
println(original[0].n)
copy[0] = { n: 3 }
println(original[0].n)
```

```output
2
2
```

Both lines print 2, for different reasons. First we wrote to the one shared record. Then we replaced a slot in the copy. That slot now names another record, but the original slot still refers to the old one. A slice copies slots, not everything reachable through them.

## Repeat a reference

```y,runnable
let grid = [[0]; 3]
grid[0][0] = 7
println(grid)
```

```output
[[7], [7], [7]]
```

The inner array was made once. Repetition placed a reference to it in every outer slot. The same issue occurs when filling an array with an existing record or map. Repeating numbers does not have this problem.

## Create independent rows

```y,runnable
let grid: [[long]] = []
for i in 0..3 {
    grid += [i]
}
grid[0][0] = 7
println(grid)
```

```output
[[7], [1], [2]]
```

This time each turn creates a fresh array. Only the first row changes. Once you have learned about [callbacks](closures.md), you can also supply a row-producing function to `fill`.

## Understand what a constant protects

```y,runnable
let scores = [4, 5]
const view = scores
scores += 6
println(view)
```

```output
[4, 5, 6]
```

The constant name prevents an update **through that name**. Another name can still update the array. Use a copy for a snapshot. A [readonly parameter](06-functions-and-closures.md) similarly describes how a function may use a value, not whether anybody else has a reference.

**Try it.** Change the last example to initialize `view` with `scores[:]`. Explain why the answer changes. Would the same edit make a completely independent snapshot of the grid above?
