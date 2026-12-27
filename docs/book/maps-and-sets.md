# Maps

If an input file supplies city names, you cannot list them as fields in a type. A map turns each name into a key. A [set](sets.md) is enough when you only need to remember which names occurred.

## Look up a key

```y,runnable
let temps = { "Lima": 22, "Oslo": 7 }
println(temps["Lima"] ?? -1)
```

```output
22
```

The quotes matter: `{ city: 22 }` is a record; `{ "city": 22 }` is a map. A lookup returns an option because any string could be missing. Dot access on a string map asserts that the key exists. Use brackets for input you do not control.

## Distinguish a missing entry from zero

```y,runnable
let counts = { "red": 0 }
println("red" in counts)
println("blue" in counts)
```

```output
true
false
```

`in` asks about the key, not the value. The first test is true even though the value is zero. If only the number matters, `counts["blue"] ?? 0` can treat absence and zero alike.

## Insert and update

```y,runnable
let names: {long => str} = {}
names[7] = "Ada"
names[7] = "Grace"
println(names.length)
```

```output
1
```

The second assignment replaces the value. There is still only one entry. Start with an annotated empty map for non-string keys such as numbers or Booleans. All values must have the same type.

## Read before changing an entry

```y,runnable
let seats = { "A": 3 }
let previous = seats.get("A")
seats.put("A", 4)
println(previous)
println(seats["A"])
```

```output
3
4
```

`get` is the method spelling of a bracket lookup. The option records what was there at the time. `put` changes the map and returns no value. A saved option containing a record still refers to that record; it is not a deep copy.

## Visit pairs

```y,runnable
let prices = { "tea": 3, "cake": 5 }
for item, price in prices {
    println(item, ": ", price)
}
```

```output
tea: 3
cake: 5
```

Iteration follows insertion order. With one loop name you get just the keys. `keys(prices)` and `values(prices)` make separate arrays in that order. Like records, maps alias and compare by identity.

## Remove a key

```y,runnable
let prices = { "tea": 3, "cake": 5 }
println(prices.remove("tea"))
println(prices.remove("tea"))
println(prices.has("cake"))
```

```output
3
none
true
```

The first removal returns the old price, the second returns `none`. The cake entry remains. Use `has` as a method spelling of the membership test. `clear()` drops every entry; `is_empty()` tests whether any remain. Both `prices.len()` and `prices.length` give the count.

## Keep a list while editing the map

```y,runnable
let stock = { "A": 1, "B": 2, "C": 3 }
let earlier = keys(stock)
stock.remove("B")
stock["B"] = 5
println(earlier)
println(keys(stock))
println(values(stock))
```

```output
[A, B, C]
[A, C, B]
[1, 3, 5]
```

Deleting and reinserting B makes it the newest entry. Assigning to an existing key would leave its position unchanged. If a traversal needs to delete entries, iterate over a separate list of keys rather than changing the collection under the traversal.

## Accumulate counts

```y,runnable
let counts: {str => long} = {}
for word in ["rain", "sun", "rain"] {
    counts[word] = (counts[word] ?? 0) + 1
}
println(counts["rain"] ?? 0)
```

```output
2
```

Follow the first and third turns. On the first, the missing entry contributes zero. The assignment inserts one. On the third, the lookup now contributes one, so the assignment stores two. This pattern does not need a separate initialization pass.
