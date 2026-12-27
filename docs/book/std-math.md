# std.math — Choose numeric operations

Start with the ordinary operators for arithmetic. Reach for `std.math` when you need a particular overflow policy, a numerical function or a calculation over an array. The unqualified numeric prelude already includes `min`, `max`, `abs` and `clamp`.

## Separate size from direction

```y,runnable
import std.math;
let change = -7
println(math.abs(change))
println(math.sign(change))
```

```output
7
-1
```

The size answers “how far?” The sign answers “which way?” A change of zero has sign zero. Use `fabs` and `fsign` for floating-point inputs. One signed integer needs special care: the positive counterpart of `LONG_MIN` does not fit in a `long`. Its absolute value wraps back to `LONG_MIN`.

## Apply one bound at a time

```y,runnable
import std.math;
let requested = 12
let valid = math.max(1, requested)
println(math.min(10, valid))
println(math.clamp(requested, 1, 10))
```

```output
10
10
```

Despite its name, `max` enforces a **lower** bound here. The result cannot be smaller than one. The call to `min` then enforces the upper bound. Both lines select the same value for a range with ordered endpoints. Try zero and a value inside the range.

## Require an exact decimal field

```y,runnable
import std.math;
let token = " 15 "
println(token to long)
println(math.parse_long(token))
```

```output
15
none
```

The conversion trims the surrounding spaces. The parser does not. Use `parse_long` when a space would make a field malformed. Neither choice makes a negative number suitable as an array length. Check the range required by your application after parsing.

## Reject an out-of-range total

```y,runnable
import std.math;
let result = math.add_checked(math.LONG_MAX, 1)
println(result == none)
```

```output
true
```

The mathematical result is one beyond the largest signed long. A checked addition returns an option. Use the same policy for intermediate products: checking a final sum cannot repair a multiplication that already overflowed.

## Check every intermediate operation

```y,runnable
import std.math;
def remaining(budget: long, count: long, price: long) -> long? {
    let some(cost) = math.mul_checked(count, price) else {
        return none
    }
    math.sub_checked(budget, cost)
}
println(remaining(20, 3, 4))
println(remaining(20, math.LONG_MAX, 4))
```

```output
8
none
```

The large product has no representable answer, so the second call never performs the subtraction. A negative remainder would be different: the arithmetic might be valid even if the budget is too small.

## Stop at the boundary

```y,runnable
import std.math;
println(math.add_saturating(math.LONG_MAX, 1))
```

```output
9223372036854775807
```

Saturation gives the nearest representable endpoint. This can suit a display counter but not an invoice that must remain exact. The `_wrapping` functions express a different policy: keep the low bits. Each of addition, subtraction and multiplication offers these choices.

## Make wraparound deliberate

```y,runnable
import std.math;
println(math.add_wrapping(math.LONG_MAX, 1) == math.LONG_MIN)
println(math.sub_wrapping(math.LONG_MIN, 1) == math.LONG_MAX)
```

```output
true
true
```

Both are true. In this policy the next integer after the top of the range is the bottom. `mul_wrapping` chooses the same low-bit policy for a product. If an application should stay at an endpoint, use `sub_saturating` or `mul_saturating` instead. Decide on the policy before choosing a spelling.

## Double a large counter

```y,runnable
import std.math;
let n = math.LONG_MAX
println(math.mul_saturating(n, 2))
println(math.mul_wrapping(n, 2))
```

```output
9223372036854775807
-2
```

The first result stayed at the maximum. The second kept only the low 64 bits of the product. Interpreted as a signed integer, that bit pattern is negative. If neither result is acceptable, use `mul_checked` and handle absence.

## Simplify a ratio

```y,runnable
import std.math;
let divisor = math.gcd(18, 24)
println(18 / divisor, ":", 24 / divisor)
```

```output
3:4
```

Both numbers are divided by their greatest common divisor. The simplified ratio is `3:4`. For a shared period instead of a shared divisor, look at `lcm`. For an integer square root, `isqrt` avoids a floating conversion.

## Schedule a shared event

```y,runnable
import std.math;
println(math.lcm(4, 6))
```

```output
12
```

One lamp blinks every four seconds, the other every six. They start together. The first blinks at 4, 8 and 12. The second blinks at 6 and 12. The least common multiple gives the next time they coincide, not the number of times either one blinked.

## Fit a square without cutting tiles

```y,runnable
import std.math;
let tiles = 15
let side = math.isqrt(tiles)
println(side)
println(tiles - side * side)
```

```output
3
6
```

A square of side three uses nine tiles. A square of side four needs sixteen. For a nonnegative input `isqrt` rounds the square root **down** to a whole number. Test the exact boundary with 16. If a negative input means bad data, reject it first; the function returns zero in that case.

## Inspect a mask

```y,runnable
import std.math;
let mask = 0b1011000
println(math.popcount(mask))
println(math.ctz(mask))
```

```output
3
3
```

Both answers happen to be 3. The first counts set bits anywhere. The second counts the run of zeros starting from the low end. Try `0b1011001`: only the second count drops to zero. `clz` counts zeros from the high end of the 64-bit word. Both zero-count operations give 64 for an all-zero word.

## Count significant binary digits

```y,runnable
import std.math;
let n = 0b1001
println(64 - math.clz(n))
```

```output
4
```

We excluded the 60 leading zero bits. Both zero bits **inside** the numeral still count. Change `n` to zero. The expression now gives zero, although printing the number as text still takes a digit.

## Rotate rather than discard bits

```y,runnable
import std.math;
println(math.rotl(1, 3))
println(math.rotl(1, 64))
```

```output
8
1
```

A left rotation returns bits that leave the high end to the low end. After one circuit of a 64-bit word the original value is back. This is not what a left **shift** promises.

## Round a small capacity up

```y,runnable
import std.math;
println(math.next_pow2(17))
println(math.next_pow2(32))
```

```output
32
32
```

Both requests give 32. The next power is inclusive of an exact power of two. Check that the input is a sensible capacity before using the answer to size an allocation. The result type is still a signed long.

## Choose a rounding rule

```y,runnable
import std.math;
let x = -1.5
println(math.floor(x))
println(math.ceil(x))
println(math.trunc(x))
println(math.round(x))
```

```output
-2.000000
-1.000000
-1.000000
-2.000000
```

`floor` goes down, `ceil` goes up, `trunc` moves toward zero, and `round` takes a halfway case away from zero. All return floats. This last rule is distinct from the tie rule when [formatting text](formatting.md). Try 2.5 and compare `math.round(x)` with `f"{x:.0f}"`.

## Keep the sign of a fraction

```y,runnable
import std.math;
let n = -3.25
println(math.trunc(n))
println(math.fract(n))
```

```output
-3.000000
-0.250000
```

The fractional part is what remains after truncating toward zero. Subtracting `floor(n)` instead would give a nonnegative offset, here 0.75. `fabs` removes a floating sign; `fsign` reports the direction as a float. Use `sign` for an integer.

## Interpolate between two samples

```y,runnable
import std.math;
println(math.lerp(10.0, 30.0, 0.25))
```

```output
15.000000
```

A quarter of the gap is 5, so the result is 15. The function does not clamp the fraction. Use `clamp(t, 0.0, 1.0)` first when the result must remain between the endpoints.

## Work in radians

```y,runnable
import std.math;
println(math.sin(math.pi / 2.0))
```

```output
1.000000
```

For a worked example see [Distances and Directions](math-directions.md). A quarter turn is half of pi radians, so the result is near 1. Use `atan2(y, x)` to recover a direction from both coordinates. For a vector length use `hypot(x, y)`; it need not form an unscaled square of a very large coordinate.

## Recognize exceptional values

```y,runnable
import std.math;
println(math.is_finite(math.inf))
println(math.is_nan(math.nan))
```

```output
false
true
```

These print false and true. Do not use equality with NaN as a test for NaN. `floor`, `ceil`, `trunc` and `round` also express different choices. Compare `floor(-1.5)` with `trunc(-1.5)`: the first goes down to -2, the second toward zero to -1.

## Name the exceptional case

```y,runnable
import std.math;
println(math.is_inf(math.log(0.0)))
println(math.isnan(math.sqrt(-1.0)))
```

```output
true
true
```

The logarithm approaches negative infinity as its positive input approaches zero. A negative argument to the real square root has no real result. `isnan` is another spelling of `is_nan`. An infinity is not a NaN, even though neither value is finite.

## Choose between a number and a missing measurement

```y,runnable
import std.math;
println(math.fmin(6.0, math.nan))
println(math.fmax(math.nan, 6.0))
println(math.is_nan(math.fmin(math.nan, math.nan)))
```

```output
6.000000
6.000000
true
```

When only one input is NaN, these operations prefer the number. If neither input is a number, the result is NaN. That is a useful policy for some measurements, but it would conceal an error if every observation had to be valid. Check inputs first in that case. `isnan` is another spelling of the NaN test. Use `is_inf` for infinity.

## Inspect the sign of zero

```y,runnable
import std.math;
println(math.neg_zero == 0.0)
println(math.is_signed_zero(math.neg_zero))
println(math.is_signed_zero(math.fabs(math.neg_zero)))
```

```output
true
true
false
```

The two zeros compare equal. `is_signed_zero` asks specifically about negative zero, not about every negative number. Taking the absolute value gives positive zero.

## Choose a logarithm

```y,runnable
import std.math;
println(math.log2(8.0))
```

```output
3.000000
```

Two raised to the third power gives eight. Use `log10` for powers of ten and `log` for the natural logarithm. Their common input domain is positive numbers. For the inverse operation, `exp2(x)` raises two to a power, `exp(x)` uses the natural base, and `pow(base, x)` accepts a chosen base.

For very small changes, first forming `1.0 + x` can round away the change. `log1p(x)` computes the logarithm of that sum without requiring you to form it first. `expm1(x)` plays the corresponding role for `exp(x) - 1.0`.

## Recover an exponent

```y,runnable
import std.math;
println(math.exp2(3.0))
println(math.log10(1000.0))
println(math.log(math.e))
```

```output
8.000000
3.000000
1.000000
```

Pick the base first. `exp2` raises two to the supplied power. `log10` asks for a power of ten. The plain `log` uses the constant `e` as its base. Use `exp` to go back from a natural logarithm. For a base supplied by the program, `math.pow(3.0, 2.0)` computes three squared.

## Avoid losing a small change

```y,runnable
import std.math;
let change = 1.0e-20
println(1.0 + change == 1.0)
println(math.log1p(change) > 0.0)
```

```output
true
true
```

The change itself is representable. Adding it to 1.0 rounds the sum back to 1.0. By passing the **change** to `log1p` directly we keep its effect. A default six-decimal printout would hide the difference, which is why the second line tests the sign.

## Subtract one without losing the change

```y,runnable
import std.math;
let step = 1.0e-20
println(math.exp(step) - 1.0 == 0.0)
println(math.expm1(step) > 0.0)
```

```output
true
true
```

This is the inverse problem. The rounded exponential is already 1.0 by the time the subtraction runs. `expm1` computes the small difference directly. Test the sign rather than printing with six decimal places: at that precision the two results look identical.

## Inspect the next representable number

```y,runnable
import std.math;
let after = math.nextafter(1.0, 2.0)
println(after > 1.0)
println(f"{after:.17f}")
```

```output
true
1.00000000000000022
```

The next number is larger than one even though the default display rounds both to the same six decimal places. `fbits` returns the stored bits as a long and `bitsf` turns those bits back into a float. An ordinary `as long` would instead convert the value numerically.

## Compare a representation with a value

```y,runnable
import std.math;
println(math.fbits(-0.0) == math.fbits(0.0))
println(math.bitsf(math.fbits(1.5)))
```

```output
false
1.500000
```

The zeros are numerically equal but have different bit patterns. `fbits` copies the representation into a `long`. `bitsf` interprets a pattern as a float. These operations do not perform the numerical conversion that `as long` would.

## Separate a fraction from a power of two

```y,runnable
import std.math;
let parts = math.frexp(12.0)
let fraction = math.bitsf(parts[0])
println(fraction)
println(parts[1])
println(math.ldexp(fraction, parts[1]))
```

```output
0.750000
4
12.000000
```

Here `frexp` returns **two longs**. The first contains the fraction's bits. The second is an exponent. The reconstruction is `0.75` times two to the fourth power. This separates a number's scale from its significant digits.

## Compute a dot product

```y,runnable
import std.math;
let quantities = [2.0, 3.0]
let unit_costs = [4.0, 5.0]
println(math.fdot(quantities, unit_costs))
```

```output
23.000000
```

The result is `2 * 4 + 3 * 5`, or 23. Use aligned arrays of equal length. For a single array, `fsum` adds, `fmean` averages and `fvariance` measures spread. Check that a data set is nonempty before asking for a meaningful average.

## Choose the summation algorithm

```y,runnable
import std.math;
let samples = [0.1, 0.2, 0.3]
println(math.fsum_kahan(samples))
```

```output
0.600000
```

Compensated summation tracks a correction for low-order information lost to rounding. It can help when terms have widely different magnitudes, but does not make binary floating point exact decimal arithmetic. In the API, `_y` variants are Y implementations of selected kernels. The coefficient arrays and polynomial helpers support the numerical implementations; prefer the named functions such as `log` and `exp` in application code.

## Measure variation

```y,runnable
import std.math;
let data = [2.0, 4.0, 6.0]
println(math.fmean(data))
println(math.fvariance(data))
```

```output
4.000000
4.000000
```

The mean is 4. The squared deviations are 4, 0 and 4. The sample variance divides their sum by **two**, one less than the number of samples, so it too is 4. Fewer than two samples give NaN for this variance. `fmin_of` and `fmax_of` pick the endpoints instead of a measure of spread.

## Measure a spread

```y,runnable
import std.math;
let samples = [1.25, 4.0, 2.5]
let low = math.fmin_of(samples)
let high = math.fmax_of(samples)
println(high - low)
```

```output
2.750000
```

The spread depends only on the extremes. Changing 2.5 to 3.5 leaves it unchanged. For an empty array both operations return NaN. With missing observations, decide how to treat them first. The array scans start from the first element; they do not apply the two-value `fmin` or `fmax` rule to each pair.

## Change units in place

```y,runnable
import std.math;
let lengths = [1.0, 2.5]
let metres = lengths[:]
math.fscale(lengths, 100.0)
println(lengths)
println(metres)
```

```output
[100.000000, 250.000000]
[1.000000, 2.500000]
```

Scaling changed both elements to centimetres. The snapshot still holds metres. If you replace the slice with `let metres = lengths`, both names refer to the updated array.

## Update a vector in place

```y,runnable
import std.math;
let totals = [1.0, 2.0]
let delta = [3.0, 4.0]
math.faxpy(totals, 2.0, delta)
println(totals)
```

```output
[7.000000, 10.000000]
```

Each output is its previous value plus twice the corresponding change. The new entries are 7 and 10. This operation updates **the first array**. For multiplication alone use `fscale`. Use equal lengths and copy the destination first if you still need the old values.

## Compare two implementations

```y,runnable
import std.math;
let data = [1.0, 2.0, 3.0]
println(math.fsum(data) == math.fsum_y(data))
```

```output
true
```

Both calls compute 6. The `_y` form gives you the loop in Y to compare with the optimized operation. That is different from choosing a **different summation algorithm**. The same naming convention gives `fdot_y`, `fmin_of_y`, `fmax_of_y`, `fscale_y` and `faxpy_y`. Make independent copies before comparing two operations that modify their arguments.

## Keep a simulation state explicitly

```y,runnable
import std.math;
let state = [0, 0, 0, 0]
math.seed_xoshiro256(state, 42)
let value = math.rand_unit(state)
println(value >= 0.0 && value < 1.0)
```

```output
true
```

The array holds four mutable words. Seed the whole array before drawing and do not shorten it. `rand_range(state, n)` gives an integer below a suitable positive bound. `splitmix64` uses a one-word state, while `xoshiro256pp` and `xoshiro256ss` step a four-word state directly. Record which generator you used if a test needs replay.

## Locate related families

- The constants `pi`, `tau`, `e`, `ln2`, `ln10`, `sqrt2` and `phi` avoid scattering rounded decimal approximations through calculations. `cos` and `tan` take radians, like `sin`.
- `sqrt` and `cbrt` are square and cube roots. `asin`, `acos` and `atan` return angles, whereas `sinh`, `cosh` and `tanh` are hyperbolic functions.
- For integer arithmetic under a modulus use `mul_mod` or `pow_mod` rather than assuming a large ordinary product fits before taking a remainder. For these fixed-width helpers, respect the documented positive modulus limit of 2147483647. `math.inv_mod` returns zero for a missing inverse. This differs from the optional result in [std.bigint](std-bigint.md).
- The named scalar prelude helpers work without importing this module. A concrete `ndef` in the listing records one implementation; the compiler can select other numeric overloads at a call site.
- The low-level random functions take mutable state arrays. Prefer the named generator in [std.random](std-random.md) for ordinary simulations.

## Read the numerical implementation

Several names in the listing are useful mainly when following a calculation inside `src/y/std/math.y`. They have narrower assumptions than the ordinary operations. Start from the named function with the inputs you actually have.

- To trace a trigonometric function, look for `sin_y`, `cos_y` and the range reduction around `sin_cos_k`. A polynomial such as `poly_sin` or `poly_cos` expects a reduced argument, not an arbitrary angle.
- For exponentials and logarithms, follow `exp_y` and `log_y` before inspecting `log_z`, `poly_exp` and `poly_log`. `log2_dd` is a helper in the power calculation around `pow_y`. Use `log2` for an ordinary base-two logarithm.
- `poly_split` and the coefficient tables support approximations. `poly_sinh`, `poly_asin`, `poly_atan` and `poly_tanh` likewise belong to particular numerical routines. Do not alter a shared coefficient table while using the library.

## Recognize a numerical helper in an application

Find `math.sin` in [the poster](../../examples/play/poster.y). Hold the layer fixed and vary just the horizontal coordinate. Which term sets the height of a ridge and which changes how often it rises and falls? Then look for the selective import of `isqrt` in [the fixed-point helpers](../../examples/cube/fx.y). The call there does not need a module prefix.
