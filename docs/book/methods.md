# Methods, Overloads and Operators

A method is a function with a special first argument called the receiver. The receiver gives the operation a home. When you see a counter, you can look for what it knows how to do.

## Give an operation a receiver

```y,runnable
type Counter = { value: long }
def (c: Counter) advance() -> void { c.value += 1; }
let clicks: Counter = { value: 0 }
clicks.advance()
println(clicks.value)
```

```output
1
```

The receiver before the method name becomes `c` in the body. The caller sees the updated field because records alias. Declare methods at module scope. The explicit `Counter` annotation gives the literal a named receiver; an unrelated record with matching fields does not acquire its methods.

## Call a method as a function

```y,runnable
type Point = { x: long, y: long }
def (p: Point) right(dx: long) { p.x + dx }
let p: Point = { x: 2, y: 0 }
println(right(p, 3))
```

```output
5
```

This is the receiver-first form of `p.right(3)`. It lets you pass `right` as a callback. A method calling itself supplies the receiver to `self` too. When extending a type in another module, import that module directly.

## Save an unbound method

```y,runnable
type Counter = { n: long }
def (c: Counter) step(by: long = 1) -> void { c.n += by; }
let c: Counter = { n: 4 }
let move = step
move(c, 3)
println(c.n)
```

```output
7
```

`move` does not remember one particular counter. It expects both arguments, even though the method has a default. Its type is `(Counter, long) -> void`. Write `c.step()` at a direct call site to use the default. An expression like `c.step` is not a bound function.

Methods defined in the same module as the type travel with it. A method added by another module is an **extension**. You must import the extension directly. An inherent method wins over an extension; two visible extensions for the same name and receiver are ambiguous. See [imports](08-modules-and-packages.md) for the different ways to bring names into scope.

## Centralize initial state

```y,runnable
type Score = { points: long }
def new Score() { { points: 0 } }
let score = new Score()
println(score.points)
```

```output
0
```

Define a constructor beside its type. A pure constructor can choose empty buffers or a consistent initial state. When creation might fail, use a named function returning a result, as in `fs.open`.

## Overload a name

```y,runnable
def label(id: long) { f"#{id}" }
def label(name: str) { name }
println(label(7))
println(label("Ada"))
```

```output
#7
Ada
```

Y chooses from the argument types. A return type alone cannot disambiguate. Fewer implicit conversions win, then fewer defaults, then a concrete overload over a generic one. A tie needs clarification. When saving an overloaded function as a value, annotate the precise function type.

## Select an overload without calling it

```y,runnable
def label(n: long) { f"#{n}" }
def label(s: str) { s }
let as_name: (long) -> str = label
println(as_name(7))
```

```output
#7
```

There is no argument list beside `label` in the assignment. The annotation instead tells Y which function to store. The result is `#7`. Remove the annotation and check the file. Why is the name alone not enough?

## Define an operator for a domain

```y,runnable
type Step = { dx: long }
def (a: Step) + (b: Step) -> Step {
    { dx: a.dx + b.dx }
}
let right: Step = { dx: 3 }
let twice = right + right
println(twice.dx)
```

```output
6
```

The left operand is the receiver. Defining `+` also supplies the arithmetic for `+=`. At least one operand must be a named record, union, enum or distinct type. The meaning of adding two ordinary numbers cannot be changed. Prefer a named method if the operation is not what readers would expect from a symbol.

## Define an order

```y,runnable
type Interval = { days: long }
def (a: Interval) < (b: Interval) -> bool { a.days < b.days }
let week: Interval = { days: 7 }
let day: Interval = { days: 1 }
println(week >= day)
```

```output
true
```

The compiler derives `>`, `<=` and `>=` from the less-than operation. For example, `a >= b` asks whether `a < b` is false. Equality retains its [language-defined meaning](identity.md). Two different interval records can have the same duration without being the same object.
