# std.args — Parse a command line

Use `std.args` when the user should not have to remember the order of switches. Test a parser with a literal argument array first. Replace that array with `argv()` when the interface is settled.

## Describe a switch

```y,runnable
import std.args;
let p = args.parser("show", "Display names", [
    { long: "quiet", short: "q", kind: args.BOOL, help: "omit labels" }
], "NAME")
print(p.usage())
```

```output
usage: show [options] NAME

  Display names

options:
  -q, --quiet  omit labels
  -h, --help   print this message and exit
```

The parser added help automatically. Its usage string already includes a final newline. The table is shared with the parser. Leave it unchanged. A Boolean switch records presence; it does not consume a following name as its value. The tail describes the operands for the reader. Your program still has to check their count.

## Parse an option with a value

```y,runnable
import std.args;
let p = args.parser("repeat", "Print a line", [
    { long: "times", short: "n", kind: args.NUM, help: "repetitions" }
])
match p.parse(["repeat", "-n", "3", "hello"]) {
    { value: a } => println(a.get_long("times", 1)),
    { error: e } => println(e.message)
}
```

```output
3
```

The first item is skipped, just like the executable name in `argv`. This prints 3. Remove both `-n` and `3` and the accessor supplies 1. Give it a non-number to see a parse error instead. Numeric syntax does not establish that a count is positive; check that separately.

For a text option use `args.STR` and `get_str`. `has` distinguishes a supplied value from the accessor's default. Repeating an option keeps its last value.

## Read a text option twice

```y,runnable
import std.args;
let p = args.parser("label", "Print a label", [
    { long: "ink", short: "i", kind: args.STR, help: "text color" }
])
match p.parse(["label", "-i", "red", "--ink=green"]) {
    { value: a } => println(a.get_str("ink", "black")),
    { error: e } => println(e.message)
}
```

```output
green
```

`-i` and `--ink` are two spellings of the same option. The lookup uses its long name **without** the dashes. Remove the last argument to get `red`. Leave only the program name to get `black`. What happens if you leave `-i` on its own? The parser needs its value before the accessor can supply a default.

## End option processing

```y,runnable
import std.args;
let p = args.parser("show", "Show a name", [])
if let { value: a } = p.parse(["show", "--", "-draft"]) {
    println(a.positional)
}
```

```output
[-draft]
```

After `--` even a leading dash belongs to the operand. A lone `-` can be a value or operand without the separator. On `--help` inspect `a.help` before checking positional arguments. Report `e.program`, `e.index` and `e.message` on a parse failure.

## Disable a switch explicitly

```y,runnable
import std.args;
let p = args.parser("show", "Display names", [
    { long: "quiet", short: "q", kind: args.BOOL, help: "omit labels" }
])
if let { value: a } = p.parse(["show", "-q", "--no-quiet"]) {
    println(a.has("quiet"))
}
```

```output
false
```

The last occurrence wins, so the result is false. For a Boolean, `has` means enabled. For a string or number, it means a value was supplied, even an empty string or zero. Give the accessor the long name without the two dashes.

## Point to a bad argument

```y,runnable
import std.args;
let p = args.parser("show", "Display names", [])
if let { error: e } = p.parse(["show", "Ada", "--typo"]) {
    println(e.program, " at ", e.index, ": ", e.message)
}
```

```output
show at 2: unknown option '--typo'
```

The index counts positions in the original array, including the program name. This makes it possible to point to the spelling the user actually supplied. A parse error is not a request for the default value. The usual action is to explain it on standard error and exit unsuccessfully.

## Check the numeric syntax

```y,runnable
import std.args;
println(args.num_ok("-2"))
println(args.num_ok("+2"))
```

```output
true
false
```

The outputs are true and false. Numeric options take up to eighteen decimal digits with an optional leading minus, no plus or surrounding whitespace. This is a narrower spelling than `to long` accepts. Choose `STR` and parse the string yourself if the input follows a different grammar.

## Follow an option in a real program

In [the cube command](../../examples/cube/cube.y), find the declaration of the `frames` option. Trace it from the option table through the parse result to the point that stops the loop. The default and an explicit zero both pass the same count. Why does that count mean “wait for a key” in the terminal loop but “draw no frames” with `--no-tty`?
