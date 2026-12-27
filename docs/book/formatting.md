# Formatting for People

When you format a value, you ask for a particular piece of text. The value itself does not change. First write a sentence. Then work on one field at a time.

## Insert a value

```y,runnable
let guests = 3
println(f"Set {guests + 1} places.")
```

```output
Set 4 places.
```

The `f` introduces a format string. A pair of braces encloses a Y expression. The expression runs first and its value supplies text for that position. The result is `Set 4 places.`, not the spelling of the expression.

## Print braces

```y,runnable
let key = "name"
println(f"{{{key}}}")
```

```output
{name}
```

Double a brace to display it literally. The two outside pairs provide literal braces. The inner pair delimits the expression. A plain string needs no such doubling.

## Choose decimal places

```y,runnable
let price = 2.5
println(f"Price: {price:.2f}")
```

```output
Price: 2.50
```

The colon introduces a specification. `.2f` asks for two places after the decimal point. The text is `Price: 2.50`. Calculations still use `price`, not a rounded value read back from that text.

## Round a tie

```y,runnable
println(f"{0.125:.2f}")
println(f"{0.375:.2f}")
```

```output
0.12
0.38
```

Both inputs are exactly halfway between two candidates. At a tie the last retained digit is even. Both fractions above have exact binary representations. Many decimal fractions do not; printing more places can reveal that difference.

## Present a proportion

```y,runnable
let completed = 0.125
println(f"{completed:.1%}")
```

```output
12.5%
```

The percent format multiplies by one hundred for display and includes the sign: `12.5%`. Start from a fraction, not a number already multiplied by 100. Use `e` instead of `f` for scientific notation when magnitudes vary widely.

## Choose a base

```y,runnable
let mask = 31
println(f"{mask:x}")
println(f"{mask:#x}")
```

```output
1f
0x1f
```

Lowercase `x` selects hexadecimal; `#` adds a prefix. The two lines show `1f` and `0x1f`. Try `b` for binary, `o` for octal or `X` for uppercase hexadecimal. None changes the bits stored in `mask`.

## Use a fixed minimum width

```y,runnable
let id = 42
println(f"item-{id:05d}")
```

```output
item-00042
```

`d` asks for decimal digits. The width of five is a minimum; the leading zero specifies padding. The result is `item-00042`. Change the identifier to 123456 and all six digits will still appear.

## Group digits

```y,runnable
let amount = 1234567
println(f"{amount:,}")
```

```output
1,234,567
```

An underscore can be used in place of the comma. This is display text, not a suitable input for `to long`. For a data file use the format its reader expects.

## Align a label

The bars in this format mark the field boundaries.

```y,runnable
let label = "tea"
println(f"|{label:<8}|")
println(f"|{label:>8}|")
println(f"|{label:*^8}|")
```

```output
|tea     |
|     tea|
|**tea***|
```

`<` aligns left, `>` aligns right, and `^` centers. A character before the alignment fills the spare places. An odd extra place goes on the right. Width counts bytes, not how many cells a terminal will paint.

## Limit text length

```y,runnable
let product = "notebook"
println(f"{product:.4s}")
```

```output
note
```

Precision on a string limits bytes, unlike width, which adds padding. Do not cut arbitrary UTF-8 text at a byte boundary. Use [std.utf8](std-utf8.md) when cutting complete code points matters.

## Put the fields together

```y,runnable
let item = "tea"
let count = 4
let price = 1.5
println(f"{item:<10}{count:>3} at {price:>6.2f}")
```

```output
tea         4 at   1.50
```

Read the row from left to right. The three fields have widths ten, three and six. The words between the fields contribute their own spaces. A longer item name can push the columns apart; a width does not cap the name.

When reading a longer specification, look for fill and alignment, sign, base prefix, zero padding, width, grouping, precision and type, in that order. All are optional. A specification that does not match the type, such as `:d` for a floating value, is a compile-time error.
