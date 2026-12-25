# Values, Types & Conversions

Y is statically typed with local type inference. You can omit annotations when the compiler can determine the type from the initializer, or write them explicitly.

## Bindings

Use `let` for mutable bindings and `const` for compile-time constants:

```y,runnable
const LIMIT = 10;
let count = 3;
count += 2;
println("count:", count, "limit:", LIMIT);
```

## Scalar types

The default integer type is `long` (64-bit signed). Fixed-width integers (`i8`, `i16`, `i32`, `i64`, `u8`, `u16`, `u32`, `u64`, `byte`), floating-point `float`, `bool`, UTF-8 `str`, and arbitrary-precision `bigint` (`123n`) are also built in.

```y,runnable
let n: long = 42;
let ratio: float = 3.5;
let active: bool = true;
let big = 100000000000000000000n + 1n;
println(n, ratio, active, big);
```

## String formatting

Prefix a string literal with `f` to interpolate expressions inside `{...}`:

```y,runnable
let lang = "Y";
let bits = 64;
println(f"{lang} uses {bits}-bit longs by default.");
```

## Conversions: `as` vs. `to`

Use `as` for direct casts (such as formatting a number as `str` or truncating an integer) and `to` for checked conversions that return an option (`T?`) when the input might not fit:

```y,runnable
let label = "port " + (8080 as str);
let ok = "443" to u16;
let bad = "99999" to u16;
println(label);
println("443 valid:", ok != none, "99999 valid:", bad != none);
```
