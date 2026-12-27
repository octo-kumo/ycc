# Checked Facts, Escape and Lifetime Analysis

A type checker can prove that an expression returns a string. That does not tell you whether the string is borrowed, copied, saved after the iteration or thrown away. Later passes ask those questions using the checked program.

## Why a line number is not an expression ID

```y,runnable
def keep<T>(x: T) { x }
println(keep(3))
println(keep("three"))
```

```output
3
three
```

The body is written once. One specialization returns a number and another returns a string. A table keyed only by the line of `x` would give both occurrences one slot. Shared default arguments create a similar problem.

`checked.assign_eids` numbers syntax occurrences after renaming. Zero means unnumbered. The typed tree and its `CheckedUnit` belong together. Positions remain useful for diagnostics, but the occurrence ID is what lets later passes query the right fact. When a tree is rebuilt, its old IDs are not a source-position cache.

## Read the checked unit

Look at `CheckedUnit` in `checked.y`. Start with `expr_type` for an expression's type, `expr_alloc` for allocating conversions and `expr_ctx` for the context. Binding types, inferred returns and chosen methods let later passes distinguish a direct target from an unresolved indirect call.

The JSON codec path has another wrinkle. It needs the shape of a value to specialize generated code. A prepass supplies shape choices for a later rename pass. Its numbering does not make IDs from two different trees interchangeable.

## Inspect a function summary

Run `./ycc --dump=lifetime trace.y` on the original program. The line for `twice` includes `CPT` in this build. It describes compute, pure and total properties of the helper. It does **not** say that the outer `println` is pure.

A caller needs to know more than a callee's return type. Can the callee retain a parameter? Does it write a reference into another argument? Can it return a reference derived from the caller's storage? Function summaries communicate effects like these across calls. The unit pack carries summaries across module boundaries.

Recursive calls make the order important. `scc.y` groups functions connected by cycles into strongly connected components. Summaries can be analyzed together where no simple callee-first ordering exists. The traversal is iterative, so a long chain need not use one compiler stack frame per edge.

## Locate the last use

Save as `scratch.y`.

```y,runnable
let total = 0
for word in ["red", "green", "blue"] {
    let loud = word.upper()
    total += loud.length
}
println(total)
```

```output
12
```

```sh
./ycc --dump=lifetime scratch.y
./ycc --dump=owned scratch.y
./ycc check --gc=never scratch.y
```

Look for the allocation attributed to `upper`. In this program it is marked `[region]`. The number of bytes survives each iteration; the uppercase bytes themselves do not. This is why simply counting syntactic allocations would give the wrong answer to “do I need a collector?”

`escape.esc_unit` checks that an explicit region cannot publish short-lived data and identifies useful automatic regions. `lifetime.life_analyze` asks whether repeated allocations have a reclamation strategy. An allocation made once on startup and retained until process exit is a different problem from an equally small one repeated indefinitely.

## Split a lifetime at a scalar

```y,runnable
let sizes: [long] = []
for row in ["red blue", "green"] {
    let split = row.split(" ")
    let size = split.length
    sizes += size
}
println(sizes)
```

```output
[2, 1]
```

The split pieces are needed to compute `size`. Growing the outer array does not require them. A pass can save the number, release scratch and only then append. It cannot move the calculation of `size` to an earlier iteration or reorder effects in its initializer. Grouping statements through a last use is more precise than requiring the entire loop body to fit one region.

## Keep the observations, remove the container

```y,runnable
def observe(n: long) { println(n); n }
for i in 0..2 {
    let row = [observe(i), observe(8), observe(9)]
    println(row[0])
}
```

```output
0
8
9
0
1
8
9
1
```

A small loop-local long array read only at constant in-bounds indices can use individual frame slots. The current proof handles one to eight elements. Even when only slot zero is read, both 8 and 9 must print on each turn. Eliminating storage is not permission to drop evaluation.

Aliasing, writes, captures, a dynamic index or taking an address can invalidate this representation. The checked proof is shared by escape analysis, lifetime analysis and emission. It does not relax a source-level `noalloc` contract.

## Preserve a lookup across a write

```y,runnable
let m = { "x": 10 }
let saved = m["x"]
m["x"] = 20
if saved != none { println(saved!) }
```

```output
10
```

The answer must be 10. For a long-valued map, a local option used only for presence and unwrapping can keep the observation in a slot. A transformation that repeated the lookup at the unwrap would incorrectly print 20. Passing the option to another function or capturing it can require the ordinary representation. Map escape checks must account for keys as well as values.

## Follow ownership rewriting

Save as `saved.y`.

```y,runnable
let lines: [str] = []
for i in 0..3 { lines += f"row {i}" }
println(lines)
```

```output
[row 0, row 1, row 2]
```

Inspect `./ycc --dump=owned saved.y`. In this example look for `region$auto` and `str$hold`. The array needs a string that lasts longer than the turn creating it. A hold can place a copy outside the scratch region.

When an eligible whole program fails the first proof, `own.own_program` can rewrite string ownership. Earlier automatic regions are undone, the tree is rewritten and the analyses run again. `str$dup` copies for a borrower and `str$free` releases owned storage. The runtime operations live in `arch/own.s`. A successful proof that never needed a rewrite need not contain these calls.

Under automatic mode an unsuccessful ownership attempt need not be kept. The program can fall back to the collector. With `--gc=never` an unproved repeated allocation must instead be explained to the programmer. An explicit region violation is still an error in either mode.

## Separate warnings from rejection

`lint.lint_unit` consumes checked facts and reports warnings. Compare `./ycc check scratch.y` with `./ycc check -W scratch.y`. Extra reporting is not a new execution mode. A warning about an allocation is not equivalent to a lifetime rejection.

For regression work, compare `test/y/native/t492_lifetime_slots.y` and `t494_map_snapshot.y` with the nearby negative fixtures. A test that only checks a type cannot detect a repeated read. A test that only checks the final arithmetic answer can miss the dropped side effects of an unused initializer.
