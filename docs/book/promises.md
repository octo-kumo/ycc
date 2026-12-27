# Function Promises

The result type answers “what comes back?” A promise answers a different question, such as “can this call allocate?” The compiler checks the body and its calls. It can also infer promises that you did not explicitly require.

## Forbid heap allocation

```y,runnable
def add(a: long, b: long) noalloc -> long {
    a + b
}
println(add(19, 23))
```

```output
42
```

Only `add` carries the promise. Its caller can still print. Try returning a freshly constructed string instead, with the corresponding return type. Checking will identify the allocation. A `noalloc` function may still modify existing storage or trap. It is not a proof that the operation is safe or fast.

## Exclude external inputs

```y,runnable
def seconds(ms: long) deterministic -> long {
    ms / 1000
}
println(seconds(3200))
```

```output
3
```

The caller supplies the time instead of having the helper read a clock. `deterministic` excludes effects such as I/O, time, environment access and random input. It does not by itself forbid writing through an argument.

## Exclude visible mutation

```y,runnable
def squares(n: long) pure -> [long] {
    let out: [long] = []
    for i in 0..n { out += i * i }
    out
}
println(squares(4))
```

```output
[0, 1, 4, 9]
```

Local work on a newly created result is different from changing the caller's array. `pure` implies deterministic behavior and no observable mutation. It does not mean `noalloc`; this example deliberately builds a result.

## Rule out failure to finish normally

```y,runnable
def sum(xs: [long]) total -> long {
    let result = 0
    for x in xs { result += x }
    result
}
println(sum([4, 7]))
```

```output
11
```

The loop is bounded by the array. `total` rejects unproved traps and exits, unchecked unwraps, unbounded recursion, `while` and C-style loops. A function can be pure but not total: removing a call that might trap would change the program. A pure and total call whose result nobody uses can be removed.

## Stay within the compute subset

```y,runnable
def scale(x: f32) compute -> f32 { 2.0f * x }
println(scale(1.5f))
```

```output
3.000000
```

`compute` requires deterministic, nonallocating code with supported types and operations. It is suitable for a kernel helper. It does not schedule work or transfer data. Calling this function here is ordinary CPU execution. See [std.gpu](std-gpu.md) for dispatch.

## Require a promise of a callback

```y,runnable
def inc(n: long) noalloc -> long { n + 1 }
def apply(n: long, f: (long) noalloc -> long) noalloc -> long {
    f(n)
}
println(apply(4, inc))
```

```output
5
```

If `apply` knew only the argument and result types, an indirect call might allocate. The callback type makes the contract available inside `apply`. A more strongly promised function fits a weaker requirement, not the reverse.

The editor uses badges, not alternate source spellings: `D` for deterministic, `N` for noalloc, `P` for pure, `C` for compute and `T` for total. Inlay hints suppress implied promises. Compare the editor's badges with `ycc --dump=lifetime`. Write out a promise when losing it should break the build rather than just change a hint.
