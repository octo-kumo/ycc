# Options and Absence

A search that finds nothing has often done its job perfectly. Returning a special value such as `-1` works only when that value will never be a legitimate answer. An option keeps the question of presence separate from the data.

## Represent absence

```y,runnable
let seat: long? = none
println(seat == none)
```

```output
true
```

The question mark belongs to the type. There might be a `long` here later, but right now there isn't one. The annotation tells Y what kind of value is missing.

## Represent presence

```y,runnable
let seat = some(0)
if seat { println("assigned") }
```

```output
assigned
```

Seat zero is a real seat. A plain zero would count as false; the option is present. Write `some(0)` explicitly for a binding of type `long?`. This differs from passing a number for an [omittable parameter](06-functions-and-closures.md) written `seat?: long`.

## Ask explicitly about presence

```y,runnable
let available: long? = some(0)
println(is_some(available))
println(available == some(1))
```

```output
true
false
```

The answers are true and false. `is_some` does not look inside the option. Equality does: two present options are equal when their payloads compare equal. Two absent options are also equal. Use `value == none` to ask about absence alone.

## Use a fallback

```y,runnable
let title: str? = some("")
println("[", title ?? "Untitled", "]")
```

```output
[]
```

The two brackets meet because the title is present but empty. They are just punctuation, not an array. The program did not insert `Untitled`. `??` uses its right side only when the option is absent. Try `none`. Compare this with the ordinary string expression `"" || "Untitled"`, which tests emptiness.

## Work only on success

```y,runnable
let number = "21" to long
if let some(n) = number {
    println(n * 2)
} else {
    println("not a number")
}
```

```output
42
```

The pattern `some(n)` binds an ordinary number only in the success branch. When parsing fails, the other branch runs without pretending there was a number.

## Guard the rest of a function

```y,runnable
def room(text: str) -> str {
    let some(n) = text to long else { return "invalid" }
    f"room {n}"
}
println(room("lobby"))
```

```output
invalid
```

The `else` branch must leave: return, break, continue or exit. The compiler then knows `n` exists on the following line. Without this rule, a failed match could leave `n` uninitialized.

## Narrow an existing binding

```y,runnable
def next(n: long?) -> long {
    if n == none { return 0 }
    n + 1
}
println(next(some(7)))
```

```output
8
```

There is no second name for the payload. The failed case has returned so `n` is a number for the addition. Store a lookup or field in a local before testing it. A fresh lookup is not proof of the previous one's value.

## Follow an optional link

```y,runnable
type Contact = { name: str }
let person: Contact? = none
let name = person?.name
println(name ?? "unknown")
```

```output
unknown
```

`?.` skips the field access when the receiver is absent. If the field is already optional, the result is flattened, not wrapped again. An absent result then means either the contact or the field was missing.

## Propagate through a method

```y,runnable
let title: str? = some("notes today")
let words = title?.split(" ")
println(words?.[0])
```

```output
notes
```

The split runs only for a present title. Since `words` is now an optional array, its subscript needs its own `?.`. Replace the title with `none` and the result is `none`. A present array still enforces bounds. In particular, `some("")` would give an empty array here; guard the length before indexing arbitrary input.

## Assert presence sparingly

```y,runnable
let selected = some(5)
println(selected!)
```

```output
5
```

Postfix `!` yields the payload or traps on absence. `unwrap(selected)` does the same thing. It is reasonable for an invariant you can justify, not for arbitrary user input. Prefix `!` is different: it negates a condition.

## Teach a checked conversion

```y,runnable
type Count = { n: long }
def positive(n: long) -> Count? {
    if n <= 0 { return none }
    some({ n: n })
}
convert long to Count = positive;
println((0 to Count) == none)
```

```output
true
```

The declaration registers an exact source and destination pair at module scope. The conversion function decides what qualifies. It cannot explain a failure through `none`. When a caller needs that explanation, return a [result](results.md) instead.
