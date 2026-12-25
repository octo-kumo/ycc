# Control Flow & Expressions

In Y, blocks and `if` expressions produce values. A semicolon terminates a statement; leaving it off the final expression in a block makes that expression the block's value.

## Blocks and `if` expressions

```y,runnable
let score = 84;
let grade = if (score >= 90) {
    "A"
} else if (score >= 80) {
    "B"
} else {
    "C"
};
println("grade:", grade);
```

## Loops

Y supports `while`, range loops (`for i in lo..hi`), C-style `for (init; cond; step)`, and `foreach (item in collection)`:

```y,runnable
let sum = 0;
for i in 1..6 {
    sum += i;
};
println("sum 1..5 =", sum);

let words = ["one", "two", "three"];
foreach (w in words) {
    println("-", w);
};
```

## Cleanup with `defer`

A `defer` statement schedules an action to run when the enclosing function returns, in last-in, first-out order:

```y,runnable
def work() {
    defer println("3. cleanup first");
    defer println("2. cleanup second");
    println("1. body");
};
work();
```
