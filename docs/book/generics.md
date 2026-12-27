# Generic Functions and Types

A login name and a seat count are different types. But keeping an item in a box works the same way for either. A type parameter lets you express the common operation without throwing away the type of the item.

## Preserve an input type

```y,runnable
def identity<T>(value: T) -> T { value }
println(identity(7))
println(identity("seven"))
```

```output
7
seven
```

`T` stands for one type per specialization. No string conversion is needed. The two calls select different specializations. If two arguments are annotated `T` they must agree within the same call.

## Supply missing type information

```y,runnable
def count<T>(items: [T]) { items.length }
println(count<str>([]))
```

```output
0
```

There is nothing inside `[]` to infer the element type from. The explicit `<str>` supplies it. For a nonempty array, `count(["a"])` already has enough information.

## Pass a specialization along

```y,runnable
def repeat<T>(x: T) { [x, x] }
let twice = repeat<str>
println(twice("ok"))
```

```output
[ok, ok]
```

There are no parentheses after `repeat<str>`: this selects a function, not an array. Its type is `(str) -> [str]`. It can now be passed to any code expecting that signature. A callback position with an expected type can sometimes infer the specialization for you.

## Give two arguments independent types

```y,runnable
def pair<A, B>(a: A, b: B) -> (A, B) { (a, b) }
let (first, second) = pair("Ada", 3)
println(first, " ", second)
```

```output
Ada 3
```

Here `A` becomes `str` and `B` becomes `long`. The result preserves both. By contrast, using just `T` for both parameters would require them to agree.

## Parameterize a type

```y,runnable
type Box<T> = { item: T }
let note: Box<str> = { item: "fragile" }
println(note.item)
```

```output
fragile
```

Substitute `str` for `T` to read this declaration. `Box<long>` has the same field name, but a different field type.

## Return the receiver's element type

```y,runnable
type Box<T> = { item: T }
def (b: Box<T>) get() -> T { b.item }
let note: Box<str> = { item: "fragile" }
println(note.get())
```

```output
fragile
```

The method learns `T` from the receiver. There is no second type parameter to choose at the call. Try changing the type to `Box<long>` and the item to 42. The same method definition now returns a number.

## Require an operation

```y,runnable
def earlier<T: Ordered>(a: T, b: T) -> T {
    if a < b { a } else { b }
}
println(earlier("sun", "rain"))
```

```output
rain
```

`Ordered` admits numbers and strings. `Integer` accepts integer types including big integers. `Number` also accepts floating point. State the smallest requirement that supports the body.

## Require fields without losing the rest

```y,runnable
type Named = { name: str }
def rename<T: Named>(item: T, name: str) -> T {
    item.name = name
    item
}
let changed = rename({ name: "A", id: 7 }, "B")
println(changed.id)
```

```output
7
```

A parameter of plain type `Named` would demand the exact shape. The constraint `T: Named` permits the extra `id`. Returning `T` preserves it. The body mutates the same object, not a projected copy.

## Keep incompatible identifiers apart

```y,runnable
distinct type UserId = long;
let ada = UserId(7)
println(ada as long)
```

```output
7
```

An ordinary alias describes an existing type. A distinct type gives it a separate identity. A function accepting `UserId` should not accidentally accept a plain number or an unrelated `OrderId`. Convert at the boundary where the meaning is known.
