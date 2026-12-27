# Values, Names and Expressions

A value is a piece of data. Its type tells the compiler which operations make sense on it. A binding gives the value a name. In this chapter, work with whole numbers and ask the compiler what it knows about them.

## Give a value a name

```y,runnable
let tickets = 3
println(tickets)
```

```output
3
```

`let` introduces a binding. The right side of `=` supplies its first value. Y infers the type `long` from the integer literal `3`. It does not need a type written next to every name. This is **inference**: the compiler still knows the type before the program runs.

Change the initializer to `12`. The second line does not need to change. Now try changing the spelling of just one occurrence of `tickets`. The compiler reports a name that it cannot find.

## Change the value

```y,runnable
let tickets = 3
tickets = tickets - 1
println(tickets)
```

```output
2
```

Read the second line from the right. Subtract one from the old count, then store the result in the same binding. It prints `2`. Writing a second `let` is not how you update a binding.

## Shorten an update

```y,runnable
let tickets = 3
tickets -= 1
println(tickets)
```

```output
2
```

This prints the same answer. The operator combines subtraction and assignment. Addition, multiplication and division have corresponding forms `+=`, `*=` and `/=`. We will see later why mentioning a [more complicated destination](06-functions-and-closures.md) only once matters.

## State a constraint

```y,runnable
let tickets: long = 3
println(typeof(tickets))
```

```output
long
```

The colon introduces an annotation. The builtin `typeof` reports `long`. Replacing `3` with `"three"` would be a type error, not a request to parse English. Use annotations to communicate a contract or when the initializer alone gives too little information.

## Prevent writes

```y,runnable
const seats = 40
println(seats)
```

```output
40
```

Choose `const` when you should never write through this name. Add `seats = 50` to see the compiler reject the assignment. A constant binding is different from computing a value in a [compile-time generator](11-metaprogramming-and-compiler.md). The difference between a constant binding and a completely independent copy matters for [shared data](identity.md).

## Group a calculation

```y,runnable
println(2 + 3 * 4)
println((2 + 3) * 4)
```

```output
14
20
```

Multiplication binds more tightly than addition. The first line is two single tickets plus three packs of four. Parentheses turn the second calculation into five packs of four. Use parentheses to make your intention clear even when you know the precedence table.

## Count whole groups

```y,runnable
println(17 / 5)
println(17 % 5)
```

```output
3
2
```

Seventeen items fill three boxes of five and leave two. Integer division truncates toward zero. With a negative dividend, the remainder can be negative too. Never divide by zero.

## Keep a fraction

```y,runnable
println(17.0 / 5.0)
```

```output
3.400000
```

The decimal points make this floating-point arithmetic. The default `float` uses 64 bits. The result is displayed as `3.400000`. A zero at the end tells you about the display format, not the precision of the computation.

## Ask a yes-or-no question

```y,runnable
let available = 5
let enough = available >= 4
println(enough)
```

```output
true
```

`enough` has type `bool`. Its possible values are `true` and `false`. Try changing `available` to 4 and then 3. The equals sign in `>=` is important at the boundary.

Use `==` to compare for equality and `!=` for inequality. A single `=` assigns instead. Read `<` as “less than” and `<=` as “less than or equal to”. A [condition](03-control-flow.md) will let us use an answer to decide what happens next.

## Name the pieces

```y,runnable
let boxes = 3
let per_box = 5
println(boxes * per_box)
```

```output
15
```

A name starts with an ASCII letter or underscore, then admits digits as well. Case matters. Prefer words that describe the value. `let` is a keyword, not a name you can use for a counter. Leave the prefix `y_` to the runtime.

## Leave a note for the next reader

```y,runnable
// The supplier packs five items in each box.
let per_box = 5
println(per_box)
```

```output
5
```

Only the number appears in the output. Try changing the word `five` to `six` in the note. Nothing in the calculation changes. That is why comments are most useful for explaining decisions or constraints the code cannot express.

A line comment starts with `//`. A block comment starts with `/*` and ends at the first `*/`; block comments do not nest. Reserve `/** ... */` for descriptions an [editor](tools.md) can show.

## Continue an expression

```y,runnable
let boxes = 3
let singles = 2
let total = boxes * 5
    + singles
println(total)
```

```output
17
```

A newline normally separates complete statements. The `+` in the calculation **continues** the expression across the newline. If this were a minus sign, the compiler would read subtraction, not a new statement with a negative number. Use `;` between two ordinary statements on one line and to settle a possible continuation on the next. Inside braces it can also [discard the result](03-control-flow.md).

**Try it.** A hall has four rows with nine seats each. Five seats have been sold. Bind the row count, row size and sold count separately. Print the remaining capacity. Then print whether a group of 31 will fit. Change only the group size to 32. Which answer changes?
