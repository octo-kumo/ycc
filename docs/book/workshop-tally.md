# Workshop: Count Lines from a Pipe

Build a command called `tally`. It reads one label per line and writes one count per distinct label. Ignore empty labels, surrounding whitespace and the difference between uppercase and lowercase ASCII letters. Print labels in byte order, regardless of input order.

Decide on a sample before writing code. The first label here should appear **last** in the report.

```text
Tea
Coffee
TEA
```

There are three entries, but only two distinct labels. If the report prints three rows, normalization went wrong. If it puts tea first, the counts might be right but the ordering is wrong.

## Normalize one label

```y,runnable
def label(line: str) -> str {
    line.trim().lower()
}
println(label("  TEA "))
println(label("iced Tea"))
```

```output
tea
iced tea
```

Internal spaces are part of a label. This is why splitting every line on spaces would not work. The case operation here is deliberately ASCII; it is not a general Unicode comparison.

## Count already normalized data

```y,runnable
let counts: {str => long} = {}
for key in ["tea", "coffee", "tea"] {
    counts[key] = (counts[key] ?? 0) + 1
}
println(counts["tea"])
println(counts["coffee"])
```

```output
2
1
```

The third turn reads the value from the first. Moving the declaration of `counts` inside the loop would discard that work. Keep the declaration at the lifetime of the whole report.

## Choose a display order

```y,runnable
import std.sort;
let counts = {"tea": 2, "coffee": 1}
for key in sort.asc(keys(counts)) {
    println(f"{key}: {counts[key]!}")
}
```

```output
coffee: 1
tea: 2
```

The sorted array holds the keys, not the counts. Each name came from this map and the map is not modified in the loop. Those are the reasons the unwrap is justified. An arbitrary name from the user would not have that guarantee.

## Test the empty-label decision

```y,runnable
import std.test;
def count_line(counts: {str => long}, line: str) -> void {
    let key = line.trim().lower()
    if key == "" { return }
    counts[key] = (counts[key] ?? 0) + 1
}
let counts: {str => long} = {}
count_line(counts, "   ")
test.ck_eq("blank ignored", counts.length, 0)
count_line(counts, "TEA")
count_line(counts, " tea ")
test.ck_eq("one key", counts.length, 1)
test.ck_eq("both counted", counts["tea"] ?? 0, 2)
exit(test.report())
```

```output
  ok    blank ignored
          got 0, want 0
  ok    one key
          got 1, want 1
  ok    both counted
          got 2, want 2

3 of 3 checks passed
```

The first assertion runs before adding anything valid. The second would pass if the two tea entries were mistakenly collapsed into a single visit. The third checks the count itself. None of these tests needs an open terminal.

## Read the end of a pipe

Before attaching the counter, verify that the input loop does not stop at an empty line. Run this example locally. In a terminal send end-of-file after entering the lines.

```y,native
while true {
    let some(line) = readline() else { break }
    println(f"[{line}]")
}
```

```input
Tea

Coffee
```

```output
[Tea]
[]
[Coffee]
```

An empty line is a present, empty string. The failed match that ends the loop occurs only after the last line. Use [std.io](std-io.md) instead if your program needs explicit read errors or a strict byte limit.

## Assemble the command

Save as `tally.y`. The input loop owns the map. The helper changes it in place. The final loop runs only once the counts are complete.

```y,native
import std.sort;
def count_line(counts: {str => long}, line: str) -> void {
    let key = line.trim().lower()
    if key == "" { return }
    counts[key] = (counts[key] ?? 0) + 1
}

let counts: {str => long} = {}
while true {
    let some(line) = readline() else { break }
    count_line(counts, line)
}

for key in sort.asc(keys(counts)) {
    println(f"{key}: {counts[key]!}")
}
```

```input
Tea
Coffee
TEA
```

```output
coffee: 1
tea: 2
```

Compile once. Then use the shell to feed two different inputs to the same executable.

```sh
ycc tally.y -o tally
printf 'Tea\nCoffee\nTEA\n' | ./tally
printf '  Water  \n\nwater\n' | ./tally
```

The second command using the pipe prints just `water: 2`. The map starts empty for each run. The program keeps one entry per distinct label rather than storing every original line. Making the sorted list needs additional space for one entry per key.

## Change one requirement

Suppose reports should show the most frequent item first. Test just the new order on a fixed map before replacing the display loop.

```y,runnable
import std.sort;
let counts = {"tea": 2, "water": 1, "coffee": 1}
let order = sort.by(keys(counts), (a, b) => {
    let x = counts[a]!
    let y = counts[b]!
    if x == y { a < b } else { x > y }
})
for key in order { println(key) }
```

```output
tea
coffee
water
```

Tea wins outright. Coffee wins its tie with water on spelling. Replace `sort.asc(keys(counts))` in the complete program with the new order, leaving input and counting unchanged. Verify that only the order of the rows changes.
