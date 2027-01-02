# Records and Tuples

A temperature and the city where you measured it belong together, but they have different types. A record lets you give each part its own name.

## Name the fields

```y,runnable
let reading = { city: "Lima", degrees: 22 }
println(reading.city)
```

```output
Lima
```

Dot notation selects a field. A misspelling such as `reading.citty` fails at compile time. Unlike a map key, a field name does not come from input.

## Reuse a shape

```y,runnable
type Reading = { city: str, degrees: long }
let today: Reading = { degrees: 22, city: "Lima" }
println(today.degrees)
```

```output
22
```

`type` gives the shape a name. Fields may appear in a different order. The names and types must agree. An extra field does not silently disappear when assigned to this type.

## Use names already in scope

```y,runnable
let city = "Lima"
let degrees = 22
let reading = { city, degrees }
println(reading.city)
```

```output
Lima
```

The second `city` stands for `city: city`. Use the explicit form if the field and local names differ. For one field write `{ city: city }`; a lone `{ city }` is a block.

## Share a record

```y,runnable
let original = { degrees: 22 }
let alias = original
alias.degrees += 1
println(original.degrees)
```

```output
23
```

Updating the field changes the one object that both variables refer to. Ordinary records compare by identity, so two separate literals with identical fields are not equal.

## Keep independent coordinates

Declare a `value` record when assignment should copy the fields and equality should compare them. This works on both native and web targets. Give the literal a type so Y knows to construct a value rather than an ordinary record.

```y,runnable
type Point = value { x: long, y: long }
def right(p: Point) -> Point { p.x++; p }
let start: Point = { x: 2, y: 3 }
let path = [start, right(start)]
let saved = path[0]
path[0].x++
println(start.x, " ", saved.x, " ", path[0].x)
println(path[0] == path[1])
println(saved)
```

```output
2 2 3
true
{x: 2, y: 3}
```

`right` changes its own parameter. Returning it, storing it in an array and reading an element into a local all copy the value, including nested value fields. `path[0].x++` instead updates the element in place. The array itself still aliases. To change every point, update by index; a `for p in path` loop gives you a copy.

Use at least one field and at most 1024 bytes including alignment. Fields can hold scalar integers, `float`, `f32`, `bool` or other value records, not strings, pointers, containers or ordinary records. See [layout](layout.md) for offsets and [methods](methods.md) for writing a value back through a computed property.

## Copy and override

```y,runnable
let today = { city: "Lima", degrees: 22 }
let tomorrow = { ...today, degrees: 24 }
println(today.degrees)
println(tomorrow.degrees)
```

```output
22
24
```

The spread copies fields into a new record. Later entries win. The two readings now have different temperatures. A field holding an array would still refer to the same array; spread is shallow.

## Allow an omitted field

```y,runnable
type Station = { city: str, label?: str }
let station: Station = { city: "Lima" }
println(station.label ?? "unlabelled")
```

```output
unlabelled
```

The question mark on the **name** permits omission. Reading `label` gives an option. A field written `label: str?` must be supplied, even if you supply `none`.

## Extend a record

```y,runnable
type Located = { city: str }
type Reading = { degrees: long } extends Located;
let yesterday: Reading = { city: "Lima", degrees: 21 }
println(yesterday.city)
```

```output
Lima
```

`extends` brings fields into one flat shape. There is no nested `Located` object. End the list of parents with a semicolon. Multiple parents may supply a shared field if they agree on its type and optionality. A cycle is an error.

Extension does not make a larger record interchangeable with a smaller one. A function that needs only some fields can use a [generic constraint](generics.md).

## Unpack fields by name

```y,runnable
let where = { city: "Lima", country: "Peru" }
let { city: destination } = where
println(destination)
```

```output
Lima
```

The pattern on the left selects `city` and calls the local value `destination`. You can also use `let { city, country } = where` to bind both under their field names.

## Use positions for a small group

```y,runnable
let status: (long, str) = (200, "OK")
println(status.0)
```

```output
200
```

A tuple is a record with positional fields. Use `.0` for the first and `.1` for the second. Like records, tuples have identity. Prefer names when a reader would have to guess what the positions mean.

## Ignore a position

```y,runnable
let (code, _) = (200, "OK")
println(code)
```

```output
200
```

A pattern gives each position a local name. The underscore ignores one position deliberately. This is particularly useful when a function returns two values and you need only one.
