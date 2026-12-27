# std.regex — Match byte patterns

Choose a literal string method for a fixed substring. Use a regular expression for a family of strings, for example an identifier containing one or more decimal digits. Patterns and offsets here operate on bytes.

## Compile once

```y,runnable
import std.regex;
match regex.compile("[") {
    { value: _ } => println("compiled"),
    { error: e } => println(e.offset, ": ", e.message)
}
```

```output
1: unterminated character class at byte 1
```

An unmatched bracket is a pattern error. That is different from a valid pattern finding no matches. Compile outside the loop over input lines and reuse the successful `Re`. Quote literal text with `regex.escape` before inserting it into a pattern.

## Find a span

```y,runnable
import std.regex;
if let { value: re } = regex.compile("[0-9]+") {
    if let some(m) = re.search("room 204B") {
        println(m.start, ":", m.end, " ", m.text)
    }
}
```

```output
5:8 204
```

The end is exclusive. `search` can skip a prefix, `match` starts at the beginning and `full` requires the complete string. Try each on the same input. `search_at` and `match_at` take a starting byte offset.

## Resume at a byte offset

```y,runnable
import std.regex;
if let { value: re } = regex.compile("[0-9]+") {
    let line = "7, 204"
    println(re.match_at(line, 1) == none)
    if let some(m) = re.search_at(line, 1) {
        println(m.start, " ", m.text)
    }
}
```

```output
true
3 204
```

The comma is at offset one. `match_at` must start there. `search_at` is allowed to move forward past the comma and space. Notice that the returned offset still counts from the beginning of `line`, not from the search position. Try starting at 4, in the middle of `204`.

## Extract a group

```y,runnable
import std.regex;
if let { value: re } = regex.compile("id=(\\d+)") {
    for m in re.find("id=42 id=7") {
        println(m.group(1) ?? "missing")
    }
}
```

```output
42
7
```

The doubled backslash is for the Y literal. The pattern receives `\d`. Parentheses capture just the digits. Group zero describes the whole match. Optional groups can be absent, which is why access returns an option. A named group such as `(?<id>[0-9]+)` is read with `m.named("id")`.

## Choose which part must match

```y,runnable
import std.regex;
if let { value: re } = regex.compile("[0-9]+") {
    println(re.is_match("id=42"))
    println(re.match("id=42") != none)
    println(re.full("42x") != none)
}
```

```output
true
false
false
```

The Boolean search finds a run of digits anywhere. The second test requires the run to begin at position zero. The third accepts no leftover suffix. For validating an entire field, a successful search alone is not enough.

## Ask for a capture by name

```y,runnable
import std.regex;
if let { value: re } = regex.compile("(?<left>[a-z]+)(=[0-9]+)?") {
    if let some(m) = re.full("port") {
        println(m.named("left"))
        println(m.group(2))
    }
}
```

```output
port
none
```

The first result is `port`. The final question mark made the second group optional. Since no equals sign followed the name, that group is absent, not a present empty string. Use `m.start(1)` and `m.end(1)` for a captured range rather than the whole match's fields.

## Treat text literally

```y,runnable
import std.regex;
let literal = "a.b"
if let { value: re } = regex.compile(regex.escape(literal)) {
    println(re.is_match("acb"))
    println(re.is_match("a.b"))
}
```

```output
false
true
```

An unescaped dot would match the middle byte in both strings. Escaping makes only the second one match. When the entire search is literal, a string operation such as `contains` is simpler.

## Split on varying separators

```y,runnable
import std.regex;
if let { value: re } = regex.compile("[, ]+") {
    println(re.split("red, green   blue"))
}
```

```output
[red, green, blue]
```

The character class allows either a comma or a space. The plus consumes one or more of them as a single separator. The result is `[red, green, blue]`. This is useful for simple lists, not for fields with embedded quoted separators.

## Rearrange captured text

```y,runnable
import std.regex;
if let { value: re } = regex.compile("([a-z]+):([0-9]+)") {
    println(re.replace("box:2 bag:4", "$2 x $1"))
}
```

```output
2 x box 4 x bag
```

The two pairs of parentheses capture the name and count. In a **replacement**, `$2` inserts the count before the name from `$1`. The space between matches survives. Use `$0` for the whole match and `$$` for a literal dollar sign. This is not a backreference in the search pattern.

## Replace occurrences

```y,runnable
import std.regex;
if let { value: re } = regex.compile("[a-z]+") {
    println(re.replace_with("red 7 blue", m => m.text.upper()))
}
```

```output
RED 7 BLUE
```

The callback transforms each matched word. Unmatched bytes remain in place. For a fixed replacement use `replace`, including `$1` for a captured group. `split` instead returns the parts between matches.

A dot matches a byte, not an entire multibyte character. The shorthand classes and case-insensitive matching are ASCII-oriented. Do not expect backreferences or recursive patterns.
