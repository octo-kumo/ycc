# Flags and Bit Operations

A light panel has four lamps. A switch can be on or off independently of the others. A single integer can remember all four choices. Use this representation when the input format calls for it. For ordinary application state, four named Boolean fields may be easier to understand.

## Read from right to left

```y,runnable
let lamps = 0b1010
println(lamps)
println(f"{lamps:04b}")
```

```output
10
1010
```

These are two ways of printing the same integer. The [format](formatting.md) `04b` asks for binary digits with a minimum width of four. Number the positions from zero on the **right**. A digit of one means the corresponding lamp is on.

| Position | 3 | 2 | 1 | 0 |
|---|---|---|---|---|
| Value of a one | 8 | 4 | 2 | 1 |
| Digit in this panel | 1 | 0 | 1 | 0 |

The two lit positions contribute 8 and 2. That is why the first line is ten. The word has more than four bits; for now we are looking only at the bottom four.

## Select a position

A mask tells an operation which positions matter. To make a mask with just one bit set, start at one and shift it left.

```y,runnable
let position = 2
let mask = 1 << position
println(f"{mask:04b}")
```

```output
0100
```

The value of that mask is four, not two. Try position zero, then position three. A shift by zero leaves the original one alone. Use an in-range position for the width of the integer.

## Test a flag

```y,runnable
let lamps = 0b1010
let mask = 0b0010
let selected = lamps & mask
println(f"{selected:04b}")
println(selected != 0)
```

```output
0010
true
```

Bitwise AND keeps a one only when both inputs have a one at that position. The mask ignores everything except the lamp at position one. Change the mask to `0b0100`. The selected bits now give zero. This is a calculation on bits, not the short-circuit test `&&`.

## Turn a lamp on

```y,runnable
let lamps = 0b1000
let mask = 0b0010
lamps |= mask
println(f"{lamps:04b}")
```

```output
1010
```

Bitwise OR puts a one wherever **either** input has one. The high lamp stays on. Repeat the update just before printing. Nothing changes the second time. Adding the mask numerically instead would have carried into the next position.

## Turn a lamp off

```y,runnable
let lamps = 0b1010
let mask = 0b0010
lamps &= ~mask
println(f"{lamps:04b}")
```

```output
1000
```

The complement `~mask` has zero at the chosen position and ones everywhere else, not just in the four displayed positions. AND therefore clears exactly that position. Repeating the update has no further effect.

## Toggle a lamp

```y,runnable
let lamps = 0b1000
let mask = 0b0010
lamps ^= mask
println(f"{lamps:04b}")
lamps ^= mask
println(f"{lamps:04b}")
```

```output
1010
1000
```

Exclusive OR puts a one where the input bits **differ**. A zero mask bit leaves the corresponding input alone. A one mask bit reverses it. Use this operation for “change the current state”, not for “make sure it is on”.

## Ask about several flags

```y,runnable
let lamps = 0b1010
let required = 0b0011
let selected = lamps & required
println(selected != 0)
println(selected == required)
```

```output
true
false
```

The first test asks whether **any** requested lamp is on. The second asks whether **all** are on. What happens with `required = 0`? There are no requested lamps to find, and none missing either.

## Move a field to the bottom

Suppose three adjacent bits, positions 2 through 4, are a single number rather than three switches. Split `11010110` on paper as `110 101 10`. The middle group is the one we want.

```y,runnable
let word = 0b11010110
let moved = word >>> 2
println(f"{moved:06b}")
```

```output
110101
```

A logical right shift drops the two lowest bits and fills the top with zeroes. The field is now in the bottom three positions, but the prefix `110` is still there.

## Keep just the field

```y,runnable
let word = 0b11010110
let field = (word >>> 2) & 0b111
println(f"{field:03b}")
println(field)
```

```output
101
5
```

The mask keeps the low three bits of the shifted number. The result is five. If this format appears in several places, a named [bit layout](layout.md) can express the positions once.

## Choose a right shift deliberately

A right shift written `>>` copies the high bit of the machine word. `>>>` copies in zeroes. Start with a 64-bit word with just the top bit set.

```y,runnable
let word: u64 = 0x8000000000000000
println(f"{(word >> 63):x}")
println(f"{(word >>> 63):x}")
```

```output
ffffffffffffffff
1
```

Even with this unsigned type, the first shift fills from the high bit. Only the second extracts it as zero or one. A small positive input with a zero at the top of the word would have hidden the difference.

**Try it.** Start with all four lamps off. Turn on positions zero and three, toggle position one, then turn off position zero. The final panel should be `1010`. Verify it once by printing the digits and once by testing a mask.
