# Unions and Type Tests

An option gives one possibility a name: absence. When several alternatives carry different information, give the alternatives types or case names of their own.

## Accept one of several shapes

```y,runnable
type Circle = { radius: long }
type Square = { side: long }
type Shape = Circle | Square;
let shape: Shape = { radius: 4 }
if shape is Circle { println(shape.radius) }
```

```output
4
```

The vertical bar introduces a union. A `Shape` holds one member at a time. The test narrows `shape`, so reading `radius` is valid in that branch. Only fields shared by all members with matching types can be read without narrowing.

Narrowing follows control flow, including the right side of a short-circuit test. Reassignment invalidates it. A variable writable by a closure or accessed through its address is not a stable basis for this proof.

## Read a common field

```y,runnable
type Invoice = { id: long, amount: long }
type Notice = { id: long, text: str }
let entry: Invoice | Notice = { id: 27, text: "due" }
println(entry.id)
```

```output
27
```

The compiler can see that every member has a field named `id` of type `long`. No test is needed. Try reading `entry.amount` instead. Which possible member lacks that field?

## Return from the other case

```y,runnable
type Price = { n: long }
type Missing = { reason: str }
def total(p: Price | Missing) -> long {
    if !(p is Price) { return 0 }
    p.n
}
println(total({ n: 5 }))
```

```output
5
```

Because the other path has already returned, only a price can reach the last line of the function. The test applies to `p`, not to every expression that might produce an equal value. For a field or a lookup, bind the result to a local name first.

## Ask for a particular member

```y,runnable
type Text = { line: str }
type Code = { id: long }
let response: Text | Code = { id: 1 }
let possible = response to Text
println(possible == none)
```

```output
true
```

The response contains a code, not text, so the answer is true. The checked conversion expresses an ordinary possibility. Use `as` for an asserted member only when failure would mean an error in your reasoning. Remember that `as str` formats a value; use `to str` to test a union that actually has a string member.

## Cover both alternatives

```y,runnable
type Name = { text: str }
type Id = { number: long }
def display(user: Name | Id) -> str {
    match user {
        Name n => n.text,
        Id i => f"#{i.number}"
    }
}
println(display({ number: 7 }))
```

```output
#7
```

`match` chooses the first matching arm. Each arm binds a member and produces a string. Delete an arm and check the program: Y tells you which possibility you left out. A final `_` accepts everything that remains. Prefer explicit cases when adding a case should force a review.

## Keep identity through a match

```y,runnable
type Box = { n: long }
type Empty = { reason: str }
let box: Box = { n: 1 }
let item: Box | Empty = box
if let Box b = item { b.n = 2; }
println(box.n)
```

```output
2
```

Matching did not clone the record. A checked probe `item to Box` returns an option; `item as Box` asserts that member. Both preserve the identity of a record member. Rebinding the union later does not retarget existing aliases.
