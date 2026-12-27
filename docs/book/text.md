# Strings and Bytes

A `str` holds a sequence of bytes. It may contain ordinary text, embedded zeroes or even invalid UTF-8. Start by considering what is actually in the string, then decide how to display it.

## Write a special character

```y,runnable
println("first\nsecond")
```

```output
first
second
```

The two source characters `\n` stand for one line feed. The call prints two lines. Use `\"` for a quote inside a string, `\\` for a backslash, `\t` for a tab and `\x00` for a zero byte. A zero byte does not terminate the string.

## Preserve several lines

```y,runnable
let note = """Leave a note
by the "out" tray."""
println(note)
```

```output
Leave a note
by the "out" tray.
```

Triple quotes let the literal run across lines. Indentation inside the delimiters becomes data. Escapes still work. If you add an empty line just after the opening quotes, you will see it in the output.

## Look at one byte

```y,runnable
let name = "Ada"
println(name[0] == 'A')
```

```output
true
```

Offsets start at zero. The first byte is the byte literal `'A'`, also written `65b`. The string `"A"` has length one but is not a byte. Use `ord` for the first byte as an integer (`-1` for empty text), and `chr` to construct one byte of text.

## Distinguish a digit from its value

```y,runnable
println("7".ord())
println("7" to long)
println(chr(55))
```

```output
55
7
7
```

The first line prints 55, the byte code for the digit. The second parses the text and prints the number 7. The third converts the code back to a one-byte string. `byte_at(s, i)` reads a byte at a chosen position as a `long`. Both this function and `s[i]` need a valid index.

## Measure a string

```y,runnable
let word = "caf\xc3\xa9"
println(len(word))
```

```output
5
```

The last two bytes encode one accented letter in UTF-8. The answer is five, not four. String indexing, slicing and search positions count bytes. To step through whole code points, use [std.utf8](std-utf8.md); terminal columns are a third measure, covered in [std.tui](std-tui.md).

## Take a substring

```y,runnable
let name = "photo.png"
println(name[0:5])
```

```output
photo
```

Start at offset zero and stop **before** offset five. Omit the first number to start at zero or the second to continue to the end. Never cut through a multibyte sequence if the result must still be UTF-8.

## Search before cutting

```y,runnable
let line = "name=Ada"
println(line.index_of("="))
```

```output
4
```

The sign is at offset four. A missing substring gives `-1`, not an option. Test for a nonnegative position before doing arithmetic on it. If you need only presence, use `"=" in line`. For boundaries use `starts_with` and `ends_with`.

## Continue a search

```y,runnable
let text = "a:b:c"
println(text.index_of(":", 2))
println(text.last_index_of(":"))
```

```output
3
3
```

Both calls report 3. The first starts at offset two, so it skips the first colon. The second works from the end. The answer is an offset in the original string, not a count from the starting point. An empty search string gives no index. By contrast, `text.contains("")` is true.

## Replace a pattern

```y,runnable
let path = "one::two::three"
println(path.replace("::", "/"))
```

```output
one/two/three
```

Matches are taken from left to right without overlap. Ask `path.count("::")` how many replacements that makes. An empty pattern replaces nothing. For alternatives or variable-length matches, see [std.regex](std-regex.md).

## Normalize for comparison

```y,runnable
let answer = "  Yes  "
println("[", answer.trim(), "]")
println("[", answer, "]")
```

```output
[Yes]
[  Yes  ]
```

The brackets make the leading and trailing spaces visible. The original keeps both pairs. String methods produce results; they do not rewrite the input. To ignore ASCII case, apply `lower()` or `upper()` to the trimmed value. Neither does full Unicode case folding.

Use `trim_start()` or `trim_end()` for just one side. All three trims remove spaces, tabs, carriage returns and line feeds, not arbitrary Unicode whitespace. You may also see `strip`, `lstrip` and `rstrip` for the corresponding operations.

## Keep the empty line in the middle

```y,runnable
let text = "first\r\n\r\nlast\n"
let lines = text.lines()
println(lines.length)
println(lines[1] == "")
```

```output
3
true
```

The results are 3 and true. A carriage return just before a line feed is part of the line ending. The final newline closes the last line rather than starting a fourth. The result is an [array](04-arrays-and-slices.md), so the second line has index one.

## Pad a value

```y,runnable
let number = "42"
println(number.pad_left(5, "0"))
```

```output
00042
```

`pad_right` puts the padding on the other side; `center` splits it across both sides. Without a fill string the padding is spaces. Use `"-".repeat(5)` for a line made entirely of fill. For aligning different values in one row, try [format fields](formatting.md).

## Keep a snapshot

```y,runnable
let text = "sun"
let saved = text
text += "day"
println(saved)
println(text)
```

```output
sun
sunday
```

Appending updates the binding, not an existing string. The saved value is still `sun`. For repeated appends, use a local variable and discard each append's result. The compiler can reuse storage when it knows no earlier value still needs the bytes.

## Edit bytes instead

```y,runnable
let letters = b"cat"
letters[0] = 'b'
println(from_bytes(letters))
```

```output
bat
```

A `b` before the quotes creates a mutable byte array. `from_bytes` turns the bytes back into text. Use `s.bytes()` in the other direction. A cast of the array to `str` would format the array itself instead of decoding its contents.
