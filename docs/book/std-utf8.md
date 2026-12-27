# std.utf8 — Decode Unicode text

Y strings expose bytes. UTF-8 encodes a Unicode scalar in one to four of them. A byte offset, a scalar index and a terminal column answer different questions.

## Count code points

```y,runnable
import std.utf8;
let s = "A\xc3\xa9"
println(len(s))
println(utf8.codes(s))
```

```output
3
[65, 233]
```

The three bytes represent two code points, 65 and 233. The second starts at byte offset one. The reverse operation `utf8.chr(233)` produces the two-byte string. The unqualified `chr` produces just one byte.

## Check for invalid input

```y,runnable
import std.utf8;
let text = "A\xffB"
println(utf8.invalid_at(text) ?? -1)
```

```output
1
```

The first invalid byte is at offset 1. A valid string gives `none`, which the example displays as -1. Use this check when you need a position but do not need a whole array of scalars.

## Choose a decoding policy

```y,runnable
import std.utf8;
match utf8.codes_strict("A\xffB") {
    { value: codes } => println(codes),
    { error: e } => println(e.offset, ": ", e.message)
}
```

```output
1: invalid UTF-8
```

The strict decoder reports an error. For display where it is better to preserve the surrounding text, `codes` inserts replacements instead. Neither operation splits text into user-perceived characters. Several code points can form one displayed character.

## Measure one encoded value

The first question is about a number. The others ask what begins at a particular byte offset.

```y,runnable
import std.utf8;
let text = "A\xc3\xa9"
println(utf8.len_of(233))
println(utf8.scalar_width(text, 1))
println(utf8.scalar_width(text, 2))
```

```output
2
2
0
```

Byte two is a continuation, not the beginning of a new scalar. `scalar_width` returns zero for an invalid starting position. `len_of` likewise returns zero for an invalid scalar; `utf8.chr` returns an empty string in that case.

## Convert one scalar to text

```y,runnable
import std.utf8;
println(utf8.chr(233))
println(utf8.chr(0xd800) == "")
```

```output
é
true
```

The first call encodes one scalar as two bytes. The second number is a surrogate, not a Unicode scalar. An empty result signals that there was no scalar to encode. In particular, a single byte with value 233 is **not** the UTF-8 encoding of the first answer.

## Walk without allocating a list

```y,runnable
import std.utf8;
let text = "A\xc3\xa9"
let i = 0
while i < text.length {
    let decoded = utf8.decode_scalar(text, i)
    if decoded == 0 { break }
    println(i, ": ", decoded >> 3)
    i += decoded & 7
}
```

```output
0: 65
1: 233
```

The scalar values start at offsets 0 and 1. This compact interface stores the width in the low three bits and the code point in the remaining bits. The loop must check the input bound **before** calling `decode_scalar`. It must also handle zero before advancing; adding a width of zero would never move the cursor. Use `codes_strict` if you would rather have a diagnostic.

## Build text incrementally

```y,runnable
import std.utf8;
let text = new utf8.Builder()
text.push_str("caf")
text.push_cp(233)
println(text.build())
```

```output
café
```

`push_cp` encodes a code point, while `push_byte` appends a raw byte. Use `push_long` for decimal text and `reset` before reusing the builder for a new result. For terminal layout see [std.tui](std-tui.md).

## Reuse a builder

```y,runnable
import std.utf8;
let line = utf8.builder()
line.push_byte(35)
line.push_long(42)
let first = line.build()
line.reset()
line.push_str("next")
println(first)
println(line.build())
```

```output
#42
next
```

`builder()` is another way to create an empty builder. Byte 35 is the ASCII number sign. `push_long(42)` adds the **two digits**, not byte 42. `reset` lets you start a new line without changing the string you already built. Replace `push_long` with `push_byte` and predict the character that takes the place of the digits.
