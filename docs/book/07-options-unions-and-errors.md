# Options, Results & Unions

Y has no `null`. Absence uses option types (`T?`), recoverable errors use `Result<T, E>`, and tagged alternatives use unions with `match`.

## Options (`T?`, `none`, `!`)

Append `?` to a type when a value may be absent. Use `some(v)` or a plain value, check against `none`, and unwrap with `!` when you know a value is present:

```y,runnable
let a: long? = none;
let b: long? = some(42);
println("a == none:", a == none);
println("b! =", b!);
```

## `Result<T, E>`, `try`, and `match`

`Result<T, E>` is built in as the union of `Ok<T>` (`{ value: T }`) and `Err<E>` (`{ error: E }`). Use `try` to propagate an `Err` to the caller, or `match` to handle both arms:

```y,runnable
def first<T>(xs: [T]) -> Result<T, str> {
    if (len(xs) == 0) { return { error: "empty" }; };
    { value: xs[0] }
};

match first<long>([42]) {
    Ok<long> x => println("value:", x.value),
    Err<str> e => println("error:", e.error)
};

match first<long>([]) {
    Ok<long> x => println("value:", x.value),
    Err<str> e => println("error:", e.error)
};
```

## `if let`

Use `if let` to destructure a union or record branch inline:

```y,runnable
def check(n: long) -> Result<long, str> {
    if (n < 0) { { error: "negative" } } else { { value: n * 2 } }
};

if let { value: v } = check(21) {
    println("ok:", v);
} else {
    println("failed");
};
```
