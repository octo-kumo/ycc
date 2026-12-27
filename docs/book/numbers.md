# Numbers and Conversions

Three questions come up often. How large a value can I store? Will a calculation keep the precision I need? What should happen when a value does not fit? You can answer them separately.

## Choose an integer width

```y,runnable
let sample: i16 = -20
let wider: long = sample
println(wider)
```

```output
-20
```

Every possible `i16` fits in a `long`, so no conversion is needed in the source. The reverse is not true, even if the value of a particular `long` happens to be small.

- Signed integers `i8`, `i16`, `i32` and `i64` can be negative. `long` and `int` name the 64-bit signed type.
- Unsigned integers `u8`, `u16`, `u32` and `u64` start at zero. `byte` names `u8`. There are 256 distinct byte values, from 0 to 255.
- The number in each type name counts bits. For the same number of bits, an unsigned type reaches further above zero than a signed one. Neither `u64` nor `long` covers the entire range of the other.

## Notice when information is lost

```y,runnable
let counter: byte = 255
counter += 1
println(counter)
```

```output
0
```

The result wraps to zero in the default build. There is no ninth bit to hold 256. This is not a check that input was valid. A literal outside the destination range, such as `let counter: byte = 256`, is rejected instead. Use [checked arithmetic](std-math.md) when a calculation might exceed a limit.

## Spell a number in another base

```y,runnable
println(0b1010)
println(0o12)
println(0x0a)
```

```output
10
10
10
```

All three are ten. The prefixes indicate binary, octal and hexadecimal, respectively. The spelling does not change the value. Underscores can group digits for the reader: `1_000_000` is one million.

If the digits describe independent switches rather than a count, come back to them in [Flags and Bit Operations](bitwise.md). You do not need bit arithmetic to work through the next examples.

## Wrap an index, not a whole word

```y,runnable
println(-1 % 7)
println(mod(-1, 7))
```

```output
-1
6
```

For a seven-day calendar starting at zero, one day before day zero should be day six. `mod` follows the divisor's sign, so a positive divisor gives the desired nonnegative index. A remainder with `%` follows the dividend's sign instead.

## Limit a display value

```y,runnable
let percent = 103
println(clamp(percent, 0, 100))
println(percent)
```

```output
100
103
```

The call returns 100. It did not change the original value of 103. Supply the lower bound before the upper bound. `min(a, b)` selects the smaller value, `max(a, b)` the larger and `abs(x)` the magnitude. None of these helpers needs an import. Clamping hides out-of-range values; do not use it in place of validation.

## Grow beyond a machine word

```y,runnable
let trillion = 1_000_000_000_000n
println(trillion * trillion)
```

```output
1000000000000000000000000
```

The suffix `n` requests `bigint`. The product needs more bits than a `long` provides. Choose the wider type **before** multiplying: changing the type of an already wrapped result cannot recover lost digits. See [std.bigint](std-bigint.md) for interchange formats.

## Use a smaller floating type

```y,runnable
let sample: f32 = 2.25
println(sqrtf(sample))
```

```output
1.500000
```

`f32` uses 32 bits. This is useful when a large array of samples must fit a particular layout. Write `2.25f` without an annotation for the same literal type. A calculation mixing a `float` variable with an `f32` variable widens to `float`. An unannotated literal can take its type from the surrounding expression.

## Cast deliberately

```y,runnable
println(300 as byte)
```

```output
44
```

This integer cast keeps the low eight bits. It makes sense when you specifically want the low byte. It would be a bad way to check whether a color channel was in range.

## Check instead of truncating

```y,runnable
let channel = 300 to byte
println(channel == none)
```

```output
true
```

The checked conversion returns an **option**: a value when the conversion succeeds, or `none`. It has not changed 300 into a different valid channel. Try 255 next.

## Check a fraction

```y,runnable
let value = -3.75
println(value as long)
println(value to long)
```

```output
-3
none
```

A cast from floating point truncates toward zero. It can trap for a non-finite number or an out-of-range integer. A checked conversion requires a finite whole number in range. Check in the other direction too: `9_007_199_254_740_993 to float` is absent because this integer falls between two representable values.

## Parse a number

```y,runnable
let seats = " 42 " to long
println(seats ?? 0)
```

```output
42
```

A checked decimal parse consumes all the trimmed text. `??` supplies a fallback for absence. Try `"42 seats"`; the result is now `0`. A prefix or separator that was legal in a source literal is not necessarily legal in text input. If zero is a legitimate count, [handle absence separately](07-options-unions-and-errors.md).

## Turn a number into text

```y,runnable
let label = "room " + (42 as str)
println(label)
```

```output
room 42
```

Here the direction is reversed. We already have the number and need its characters for display. For a specific number of digits or spaces, use a [format field](formatting.md).

**Try it.** Choose a destination type for a network port in the range 0 through 65535. Try `"0"`, `"65535"`, `"65536"` and `"80/tcp"`. Which fail because of range and which because of syntax? Decide separately whether port zero is useful for your program.
