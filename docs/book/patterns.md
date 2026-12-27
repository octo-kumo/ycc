# Patterns and Guards

A pattern can both check a value and name the part you need. A match tries its arms from top to bottom. Start with a single distinction, then add detail only where the cases need different behavior.

## Match presence and absence

```y,runnable
let input = some("Ada")
match input {
    some(name) => println(name),
    none => println("no name")
}
```

```output
Ada
```

The first pattern checks for presence and binds the string to `name`. Only that arm has a `name`. The other has no payload to bind. To exercise it, replace the declaration with `let input: str? = none`.

## Test one position in a tuple

```y,runnable
def message(pair: (long, str)) -> str {
    match pair {
        (0, text) => text,
        (_, _) => "failed"
    }
}
println(message((0, "done")))
```

```output
done
```

Zero compares with the first position. The second position is bound only if the comparison succeeds. An underscore accepts a value without naming it. Try changing the status to 1.

## Compare with an existing name

```y,runnable
let target = 3
let value = 3
match value {
    (target) => println("hit"),
    _ => println("miss")
}
```

```output
hit
```

The parentheses tell Y to compare with the current value of `target`. A lone lower-case name would usually introduce a new binding and accept every value. A named constant can be matched directly.

## Share one arm between cases

```y,runnable
enum Step { North, South, East, West }
let side = Step.West
match side {
    North | South => println("vertical"),
    East | West => println("horizontal")
}
```

```output
horizontal
```

The vertical bar means either pattern can select the arm. The alternatives must agree on the names they bind. A single body could not use a value available through just one of its alternatives.

## Refine a pattern with a guard

```y,runnable
def classify(x: long?) -> str {
    match x {
        some(0) => "zero",
        some(n) if n < 0 => "negative",
        some(_) => "positive",
        none => "missing"
    }
}
println(classify(some(-2)))
```

```output
negative
```

Try all four paths. A guard can fail even when the shape matched, so it does not by itself cover the case. Put the general arm last. Here `some(_)` covers all remaining present numbers; the previous arms already handled zero and negative values.

## Nest patterns

```y,runnable
enum Reply { Waiting, Done { code: long } }
let reply = Reply.Done { code: 200 }
match reply {
    Done { code: 200 } => println("success"),
    Done { code } => println("status ", code),
    Waiting => println("pending")
}
```

```output
success
```

The first arm checks both the case and a literal field. The second needs a binding only for the remaining codes. Tuple, record, option and case patterns can nest. Use `A | B` to share an arm between alternatives when their bindings agree.
