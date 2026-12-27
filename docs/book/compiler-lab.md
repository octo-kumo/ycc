# Compiler Lab: Read Ten Small Programs

The compiler has many passes. A good experiment asks one pass one question. Use the ten files in `docs/compiler/examples/` to practice reading the output from the [front end](compiler-front-end.md), [analysis](compiler-analysis.md) and [back end](compiler-backend.md). These are much smaller than the [application examples](example-projects.md).

The commands start in the checkout root. Each linked filename opens its exact source in the offline reader. To change an example, copy the file into a scratch directory first. Run it before looking at the dump. Predict a change, rerun it and then inspect the same pass. The excerpts below are from this checkout. A register or generated suffix can change without changing the answer.

## Find the number in the token stream

Open [01-literal.y](../compiler/examples/01-literal.y). Why is there no `42` on line one of the dump?

```sh
./ycc run docs/compiler/examples/01-literal.y
./ycc --dump=tokens docs/compiler/examples/01-literal.y
```

```text
2:1  id      "println"
2:8  punct   "("
2:9  num     "42"
2:11  punct   ")"
2:12  punct   ";"
```

Line one is a comment. The first character of the number is in column nine of line two. Change `42` to `420`. The number still starts at the same place. The two punctuation tokens after it move one column. The final semicolon is an explicit separator used in these examples; the one-line programs at the beginning of the Handbook can end at the end of the file instead.

## Locate the outermost operation

Read [02-expression.y](../compiler/examples/02-expression.y). Does multiplication come first because it appears first in the tree listing?

```sh
./ycc --dump=ast docs/compiler/examples/02-expression.y
```

Look under the first argument to `println`. The parent is `Binary "+"`. Its left child is 1. Its right child is `Binary "*"` with children 2 and 3. The multiplication appears **below** the addition, yet its value is needed to finish the addition. The result is 7.

Now put parentheses around `1 + 2`. The result should be 9. Which operator has become the parent?

## Follow one binding through an update

Read [03-variable.y](../compiler/examples/03-variable.y). Count declarations of `x`, then count uses of the name.

```sh
./ycc --dump=renamed docs/compiler/examples/03-variable.y
```

Find `Decl let "x$1"`. Find the same suffix at the target of `Op-assign "+"` and at the argument of the final call. There is **one binding**, not a new declaration after the addition. The printed value is 3. Renaming identified which storage each use refers to. It did not evaluate the addition.

## Compare the call with its checked type

Read [04-function.y](../compiler/examples/04-function.y). Which name describes a function rather than a number?

```sh
./ycc --dump=types docs/compiler/examples/04-function.y
```

```text
add$1 : (long, long) -> long
a$2 : long
b$3 : long
```

The first line specifies two inputs and one result. The remaining lines belong to the two parameters. The map tells us the **type** of the result, not that this particular call produces 5. To see the call itself, ask for `--dump=ir` and find `add` in the function label.

## Identify the branch that skips the first arm

Read [05-if.y](../compiler/examples/05-if.y). The source tests whether `x > 2`. Which comparison would make it skip the first print?

```sh
./ycc --dump=ir docs/compiler/examples/05-if.y
```

```text
    cmp $2, %rax
    jle yL_2_1
```

The comparison is followed by a jump for **less than or equal**. This is the condition for skipping the first arm. When `x` is three, execution continues into the first arm and prints `big`. A later unconditional jump skips the second arm. Try two to exercise the boundary.

## Find a path back to a test

Read [06-loop.y](../compiler/examples/06-loop.y). Predict the last printed number.

```sh
./ycc --dump=ir docs/compiler/examples/06-loop.y
```

Find `yL_2_1:`. A comparison below that label allows a jump out of the loop. Near the end of the body, `jmp yL_2_1` goes to an **earlier** instruction. This is the back edge. It takes execution to the test again, not directly to the print. The values are 0, 1 and 2. When the counter reaches three, the exit wins.

## Look for an append

Read [07-array.y](../compiler/examples/07-array.y). There are four numbers in the printed array. How many were in the literal?

```sh
./ycc --dump=ast docs/compiler/examples/07-array.y
./ycc --dump=ir docs/compiler/examples/07-array.y
```

The AST says `Array literal 3 element(s)`. A later operation adds the fourth. The IR contains `call y_arr_push`. This is unlike the integer update in the third file: the spelling `+=` survived parsing, but the type of its destination led to different code.

## Relate a field name to a load

Read [08-record.y](../compiler/examples/08-record.y). Start with the checked shape before looking for memory accesses.

```sh
./ycc --dump=types docs/compiler/examples/08-record.y
./ycc --dump=ir docs/compiler/examples/08-record.y
```

The binding is `r$1 : { x: long, y: long }`. In the loads before the addition, look for the two offsets:

```text
    mov 0(%rax), %rax
    mov yg_0_r$1(%rip), %rcx
    mov 8(%rcx), %rcx
    add %rcx, %rax
```

The second field here is one eight-byte word beyond the first, measured from the pointer held in the binding. Do not confuse these accesses with the stores that initialized the allocation. Source code uses the names; this particular machine program uses offsets.

## Locate a capture

Read [09-closure.y](../compiler/examples/09-closure.y). Does the inner function take a parameter?

```sh
./ycc --dump=renamed docs/compiler/examples/09-closure.y
```

The inner function has no parameters of its own. Its expression nevertheless contains `Identifier "n$2"`. Search upward for `param n$2` in `outer`. That is the value the closure needs. In this example the call occurs before `outer` returns. Contrast that with [returning a closure](closures.md) that must keep state alive after its creator has returned.

## Check both paths of a union

Read [10-union-match.y](../compiler/examples/10-union-match.y). Predict the two printed lines. Which arm is allowed to read the field `n`?

```sh
./ycc --dump=ast docs/compiler/examples/10-union-match.y
./ycc run docs/compiler/examples/10-union-match.y
```

```text
n:7
s:hi
```

Find `Narrow to Num` and `Narrow to Text` in the tree. Inside the numeric arm the binding has the field `n`. Inside the other arm it has `s`. Look for `Match end` after the alternatives. Remove one arm in a copy and run `ycc check`. Can the remaining arm cover a value of the other record type?

**Next experiment.** Choose one of these files. Save the unoptimized and optimized IR with `--dump=ir` and `--dump=ir-opt`. Look for one instruction that changed or one that had to stay. Explain what the output would do if your explanation were wrong. That gives you a new, small test to run.
