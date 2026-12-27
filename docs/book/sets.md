# Sets

A set answers “which items have I seen?” There is no value paired with a member. When you instead care **how often** you saw each item, keep counts in a [map](maps-and-sets.md).

## Keep distinct items

```y,runnable
let cities = set{"Lima", "Oslo", "Lima"}
println(len(cities))
```

```output
2
```

A duplicate does not increase the count. The result is two. Write `let seen: {str} = set{}` for an empty string set. The type names one element type inside braces; unlike a map type there is no arrow.

## Test membership

```y,runnable
let stops = set{"A", "B"}
println("A" in stops)
println(stops.has("C"))
```

```output
true
false
```

The first test is true and the second false. The two spellings test the same thing. Neither inserts a member. `stops.length` and `stops.len()` give the number of distinct members; `stops.is_empty()` tests for zero.

## Detect the first occurrence

```y,runnable
let seen: {str} = set{}
for name in ["A", "A", "B"] {
    if seen.add(name) { println(name) }
}
```

```output
A
B
```

`add` reports whether it inserted a new member. Here it succeeds on the first and third turns, so the name A prints just once. There is no need to perform a membership test followed by a second lookup for insertion.

## Withdraw an item

```y,runnable
let pending = set{1, 2}
println(pending.remove(2))
println(pending.remove(2))
```

```output
true
false
```

A successful removal gives true. Trying to remove the same item again gives false. The first item is still present. Use `pending.clear()` to remove everything, including entries visible through aliases of this set.

## Find common members

```y,runnable
let morning = set{1, 2}
let evening = set{2, 3}
let both = morning & evening
println(both.to_array())
```

```output
[2]
```

The only common member is 2. The operation also has a method spelling, `morning.intersect(evening)`. Neither input is modified. `to_array()` gives an array for an operation that needs positions or for displaying the answer.

## Combine two lists of members

```y,runnable
let first = set{"A", "B"}
let second = set{"B", "C"}
let everyone = first | second
println(everyone == set{"C", "B", "A"})
```

```output
true
```

The union contains A, B and C, including B only once. Set equality tests membership, not object identity or insertion order. The result is true. The method spelling is `first.union(second)`.

## Find what remains

```y,runnable
let invited = set{"Ada", "Lin"}
let replied = set{"Lin"}
let waiting = invited - replied
println(waiting.to_array())
```

```output
[Ada]
```

Ada has not replied. Subtraction is directional: reversing the operands would find people who replied without being invited. The method spelling is `invited.diff(replied)`.

## Require all the members

```y,runnable
let needed = set{"pen", "paper"}
let packed = set{"paper", "pen", "tape"}
println(needed.subset(packed))
```

```output
true
```

Every necessary item is present. An extra item does not hurt. Try removing the pen and testing again. To see which items are missing, use the previous section's difference operation. For items in sorted order, see [std.collections](std-collections.md).
