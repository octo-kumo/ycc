# std.bigint — Exchange large integers

The `n` suffix and arithmetic operators already work without an import. Use `std.bigint` to move between a mathematical integer and a fixed-width byte representation, or to call an operation specialized for arbitrary precision.

## Read an unsigned magnitude

```y,runnable
import std.bigint;
let value = bigint.from_bytes_be(b"\x01\x02")
println(value)
```

```output
258
```

The first byte counts groups of 256 and the next counts units. The result is 258, not 513. The decoder interprets the sequence as an unsigned magnitude; it cannot infer a signed file format.

## Pick a storage width

```y,runnable
import std.bigint;
println(bigint.byte_len(256n))
```

```output
2
```

A single byte stops at 255. The answer is 2. The function counts magnitude bytes and returns zero for zero. If a file format requires at least one byte, handle that rule yourself.

## Pad without losing data

```y,runnable
import std.bigint;
let n = 258n
let width = 4
if bigint.byte_len(n) <= width {
    let data = bigint.to_bytes_be(n, width)
    println(data == b"\x00\x00\x01\x02")
}
```

```output
true
```

The writer pads on the left and keeps only the low bytes when given too little space. The explicit length check matters. A negative value also needs a separate sign convention; this writer stores the magnitude.

## Reduce whole counts

```y,runnable
import std.bigint;
let unit = bigint.gcd(60000000000000000000n, 45000000000000000000n)
println(unit)
```

```output
15000000000000000000
```

Both inputs exceed the range of a signed long. Keeping the literals, calculation and result in `bigint` avoids an intermediate narrowing cast. Operations that need an external source of randomness can fail; handle the module's typed error rather than assuming every numeric function is infallible.

## Handle an invalid arithmetic input

```y,runnable
import std.bigint;
match bigint.pow_mod(2n, 10n, 100n) {
    { value } => println(value),
    { error } => println(error.message)
}
```

```output
24
```

The last two decimal digits of 1024 represent the remainder 24. The exponent must be nonnegative and the modulus must be positive. Change `100n` to `0n`. The function now takes the error branch instead of inventing a remainder. The related `bigint.inv_mod` uses an **option** for a different situation: an inverse may not exist.

## Distinguish an answer from a failed computation

```y,native
import std.bigint;
match bigint.is_prime(21n) {
    { value: true } => println("probably prime"),
    { value: false } => println("composite"),
    { error: e } => eprintln(e.message)
}
```

```output
composite
```

Since 21 is 3 times 7, the expected answer is `composite`. A negative answer is a successful computation. It differs from an error obtaining the randomness needed by some inputs. `next_prime` searches **strictly after** its argument and also returns a result.

## Check the units of a size argument

`random(n)` reads **bytes**. Its value can have fewer significant bytes if the first byte is zero. `random_prime(n)` also counts bytes, whereas `random_prime_bits(bits)` counts bits. The latter two request a probable prime of the indicated size. All three calls are fallible. The API distinguishes this from `byte_len`, which only measures an existing value.
