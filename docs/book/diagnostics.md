# Read and Repair a Diagnostic

A diagnostic is a message about a particular place in your source. The first program in each pair below is **intentionally wrong**. Save just that program in `repair.y` and run `ycc check repair.y`. Read the message. Try a one-line change before comparing your answer with the working version.

## Locate the first problem

```y,error
let count = 4
println(cout)
```

```diagnostic
2:9: error: undefined variable 'cout'
```

Start with `2:9`. Go to line two. Count from one: `println(` takes the first eight columns. Column nine starts the **use** of `cout`. Now go back to where you meant to define it. Check scope as well as spelling. In this case the names differ by one letter.

```y,runnable
let count = 4
println(count)
```

```output
4
```

Try changing **both** names to `total`. The name itself is your choice. Agreement between the definition and the use is what matters.

## Read backwards from the end

```y,error
println("hello"
```

```diagnostic
1:16: error: unexpected end of input (expected ',' or ')')
```

The opening parenthesis started an argument list. After the string, the parser can accept a comma and another argument, or it can accept a closing parenthesis. It cannot accept the end of the file. The location is where the parser ran out of input, not where the missing pair began.

```y,runnable
println("hello")
```

```output
hello
```

In a longer example look back to the last unmatched parenthesis, bracket, brace or quote. Change just that delimiter and check again before changing any types.

## Decide which side should change

```y,error
let value: long = "42"
println(value)
```

```diagnostic
1:1: error: let 'value': expected long, got str
```

The annotation is the **expected** type. The expression after the equals sign is what the compiler **got**. Do not remove the annotation automatically. Are these digits a number you will add to, or text such as a room label that could start with zero?

```y,runnable title="Keep a number for arithmetic"
let value: long = 42
println(value + 1)
```

```output
43
```

If your data is a label, keep the quotes instead.

```y,runnable title="Keep a label as text"
let value: str = "042"
println(value)
```

```output
042
```

For text that arrived from a file, neither editing the literal nor simply asserting its type is an option. Use a [checked conversion](numbers.md) and decide what to do if it fails.

## Supply the missing type

```y,error
let names = []
names += "Ada"
println(names)
```

```diagnostic
1:1: error: the type of 'names' is not fully known (annotate it)
```

The array has no first element to inspect. The later append does not fill in the missing type of the earlier declaration. Give the compiler the one fact it needs at that point.

```y,runnable
let names: [str] = []
names += "Ada"
println(names[0])
```

```output
Ada
```

You still start with zero entries. Supplying a type is different from adding a dummy first entry such as an empty string.

## Recognize a property

```y,error
let animals = ["bee", "cat"]
println(animals.length())
```

```diagnostic
2:23: error: array has no method 'length'
```

But the array does have a length. The word to notice is **method**. The parentheses requested a call. Read the property without them.

```y,runnable
let animals = ["bee", "cat"]
println(animals.length)
```

```output
2
```

Writing `len(animals)` also works. This time the parentheses belong to a call of the free function `len`.

## Take the question mark seriously

```y,error
let prices = {"tea": 3}
println(prices["tea"] + 1)
```

```diagnostic
2:23: error: '+' left operand: expected long, got long?
```

Read the types all the way to the punctuation. A lookup yields `long?` even if you can see the key on the previous line. The addition needs a number. This time, a missing price should cancel the calculation rather than imply a price of zero.

```y,runnable
let prices = {"tea": 3}
if let some(price) = prices["tea"] {
    println(price + 1)
} else {
    println("price unavailable")
}
```

```output
4
```

Change the lookup key to `"coffee"`. The calculation is skipped. Adding `!` instead would merely move the problem from a compile-time diagnostic to a runtime trap. See [Options and Absence](07-options-unions-and-errors.md).

## Notice a warning even when the build succeeded

```y,warning
let x = 1
if x > 0 { x == 2 }
println(x)
```

```diagnostic
2:14: warning: the result of '==' is not used; did you mean '='?
```

This one compiles. It compares `x` with two and then discards the answer. Run it: the result is still 1. If the intention is to change the binding, use an assignment.

```y,runnable
let x = 1
if x > 0 { x = 2 }
println(x)
```

```output
2
```

A warning describes legal code that merits attention. A clean check alone does not prove that a program gives the right answer. Keep examples of the expected behavior as [tests](std-test.md).

## Report the problem to another tool

Put the original misspelling back in `repair.y` and run `ycc check --diagnostics=json repair.y`. This time look at the individual fields on standard error.

- `severity` is `error`. The process exits unsuccessfully.
- `code` is `Y101`, a static semantic error. A missing parenthesis is instead a syntax error, `Y100`. The unused comparison above is a warning, `Y200`.
- `file` identifies the source. `line` and `column` are 2 and 9 for this misspelling.
- `message` names the undefined variable. Use it to explain the error to a person rather than parsing the wording to classify the error.

If an imported file is named, open **that file** at the reported position. If a clean check is followed by an incorrect result, first make sure you rebuilt the executable. Then reduce the input to the smallest case that shows the difference.
