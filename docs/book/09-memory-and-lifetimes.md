# Memory, Lifetimes & Regions

`ycc` analyzes allocation lifetimes at compile time. Temporary allocations are grouped into regions and reclaimed automatically.

## `--gc=auto` vs. `--gc=never`

When every repeated allocation is proved reclaimable, the compiled binary contains no garbage collector. Under the default `--gc=auto`, a program that cannot be proved links the Boehm collector automatically; under `--gc=never`, unproved repeated allocations are compile-time errors.

## Explicit `region` scopes

A `region { ... }` block reclaims temporary allocations made inside it as soon as the block exits:

```y,runnable
def format_items(n: long) -> long {
    let total = 0;
    for i in 0..n {
        region {
            let tag = f"item-{i}";
            total += len(tag);
        };
    };
    total
};

println("total bytes:", format_items(5));
```

## `noalloc` promises

Functions marked `noalloc` are checked by the compiler to guarantee they perform no heap allocations—useful for tight loops, kernels, and real-time paths:

```y,runnable
def add_fast(a: long, b: long) noalloc -> long {
    a + b
};
println(add_fast(19, 23));
```

## Inspecting ownership and lifetimes

Use `--dump=owned` to see where string copies and frees are inserted, and `--dump=lifetime` to see every allocation and which region reclaims it:

```console
$ ./ycc --dump=lifetime app.y
$ ./ycc --dump=owned app.y
```
