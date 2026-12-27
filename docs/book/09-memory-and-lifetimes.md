# Memory, Lifetimes & Regions

Ask two different questions about each object. Who can still reach it? When is its storage reusable? An alias affects the first answer. An allocation in a loop makes the second answer especially important.

## Start with the default

```y,runnable
let total = 0
for word in ["red", "green", "blue"] {
    let loud = word.upper()
    total += loud.length
}
println(total)
```

```output
12
```

Each uppercase string is used only to obtain a number. Keeping that number does not keep the string. In contrast, saving every uppercase string in a list would require them to survive their turns.

Under `--gc=auto`, the default, Y tries to prove how repeated allocations are reclaimed. A proved single-threaded program can run without a collector. Unproved repetition or threading selects a collector in automatic mode. A collector does not close files, join threads or release external device handles.

## Inspect before rewriting

Save the previous example as `words.y`.

```sh
ycc --dump=lifetime words.y
ycc --dump=owned words.y
ycc check --gc=never words.y
```

The lifetime report describes allocation sites and decisions. The owned form shows string ownership operations, not all allocations. A successful `--gc=never` check means the required reclamation proof succeeded, **not** that nothing allocated. Run with the same flag if the absence of a collector is a requirement.

`--gc=always` requests collection regardless of the automatic decision. `--gc=stress` exercises collection more aggressively. `--gc=poison` helps expose reads of freed owned strings. These are diagnostic choices, not substitutes for a lifetime boundary.

## Set an explicit boundary

```y,runnable
let count = 0
region {
    let fields = "a,b,c".split(",")
    count = fields.length
}
println(count)
```

```output
3
```

All three pieces and their container can go away together. Only an integer crosses the closing brace. The region covers allocations by callees too. A reference into it cannot be put into longer-lived storage. Explicit escape errors are not fixed by turning on the collector.

## Diagnose an escaping reference

This example is **intentionally rejected**. Check it with `ycc check`. Which value would be left after the closing brace?

```y,error
let saved = ""
region {
    let line = "  page  ".trim()
    saved = line
}
println(saved)
```

```diagnostic
4:5: error: a reference made in this region escapes to 'saved', which outlives it
```

The assignment is type-correct. Both sides are strings. The problem is **when** their storage is needed. `line` is made under the region, while the binding `saved` can still be read after that region ends. Changing the name of the inner binding cannot fix the lifetime. A JSON diagnostic identifies this class as `Y102`.

## Reuse the boundary on every turn

```y,runnable
let total = 0
for row in ["3 7", "8"] {
    region {
        for word in row.split(" ") {
            total += (word to long) ?? 0
        }
    }
}
println(total)
```

```output
18
```

The first row's scratch can be reclaimed before the second row is split. Moving `region` outside the loop would instead retain scratch until the last row. The fallback is a deliberate policy for this sum; reject malformed input in a validating parser.

## Keep the right thing outside

```y,runnable
let widths: [long] = []
for row in ["aa bb", "c"] {
    let width = 0
    region { width = row.split(" ").length; }
    widths += width
}
println(widths)
```

```output
[2, 1]
```

Grow the outer array **after** the region. Appending to outer storage inside could leave its new buffer tied to the region. The compiler also restricts spawning, forking and calls whose effects are unknown inside scratch scopes.

## Keep a copy beyond the boundary

Suppose it is the trimmed **text** that must survive. This is the repair for the earlier diagnostic.

```y,runnable
let saved = ""
region {
    let line = "  page  ".trim()
    heap { saved = line[:] }
}
println(saved)
```

```output
page
```

There are two distinct steps. `heap { ... }` requests allocation outside the region. The slice `line[:]` creates a copy **there**. A heap block does not move objects you already made. Replacing the slice with `line` would still store the original reference.

For a collection, consider every retained layer. A copied container could still point to elements in scratch storage. If possible, pass a small scalar across the boundary instead.

## Read before changing a map

```y,runnable
let counts = { "a": 1 }
let before = counts["a"]
counts["a"] = 2
println(before ?? 0)
```

```output
1
```

The read is a snapshot of the integer, not a delayed lookup. Its value is still 1. The compiler may keep a local option in slots rather than box it. For reference values, a snapshot of the reference is still an alias to the same object.

## Distinguish string ownership from aliasing

```y,runnable
let lines: [str] = []
for i in 0..3 { lines += f"row {i}" }
println(lines)
```

```output
[row 0, row 1, row 2]
```

Strings stored by a supported owner, such as a string array, can be released when overwritten, removed or no longer needed. In collector-free code, keeping two owners of the same dynamically built string can defeat that proof. Copy with `s[:]` when two independently retained strings are necessary, or transfer the value and stop using the old binding.

Do not extrapolate the string rules to arbitrary nested records, maps or closures. Inspect the report for the actual program. An outer alias, a callback or a helper storing one argument into another can extend a lifetime even when the allocation is several calls away.

## Decide whether a change helped

Compare the same input, flags and output before and after a change. Look for the particular repeated site, not just the total number of allocations. `heap_used()` gives a snapshot; subtracting two snapshots is not a count of every allocation between them. To forbid allocation in one routine, make a [function promise](promises.md) rather than changing the collector mode for the whole program.
