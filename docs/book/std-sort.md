# std.sort — Order a sequence

Choose `std.sort` when you need an ordered copy. Keep the original order if it records arrival time or the positions of another array.

## Sort without mutation

```y,runnable
import std.sort;
let arrivals = [9, 2, 5]
let ordered = sort.asc(arrivals)
println(ordered)
println(arrivals)
```

```output
[2, 5, 9]
[9, 2, 5]
```

Only the first line is sorted. `sort.desc` chooses the reverse order. `sort.sort_str` is a concrete version for strings ordered by bytes; it does not implement locale-specific collation.

## Order text, not numbers

```y,runnable
import std.sort;
let labels = ["2", "10", "1"]
for label in sort.sort_str(labels) { println(label) }
```

```output
1
10
2
```

The label `"1"` is a prefix of `"10"`, so it comes first. Both start with a byte smaller than the first byte of `"2"`. If these labels represent quantities, convert them to numbers before sorting. For largest first, try `sort.desc([2, 10, 1])`.

## Put the largest number first

```y,runnable
import std.sort;
let scores = [2, 10, 1, 2]
println(sort.desc(scores))
```

```output
[10, 2, 2, 1]
```

The duplicates remain: ordering is not deduplication. Unlike the text labels above, the number 10 precedes 2 here because of numeric value. Change the elements to strings and compare the two results.

## Define what comes first

```y,runnable
import std.sort;
let words = ["pear", "fig", "tea"]
let ordered = sort.by(words, (a, b) => len(a) < len(b))
println(ordered)
```

```output
[fig, tea, pear]
```

The comparison is a **Boolean**. It should be false for a tie. Both three-letter words come before `pear`. The sort is stable, so `fig` stays ahead of `tea`.

This differs from the signed comparator for the array methods `xs.sort` and `xs.sorted`. Use `<` rather than `<=` here. Test a duplicate, a reversed pair and a tie before relying on a custom ordering.

## Add a tie breaker

```y,runnable
import std.sort;
let words = ["tea", "fig", "pear"]
let ordered = sort.by(words, (a, b) => {
    if len(a) == len(b) { a < b } else { len(a) < len(b) }
})
println(ordered)
```

```output
[fig, tea, pear]
```

Now `fig` comes before `tea` even though it arrived second. The comparison inspects spelling only when lengths match. Sorting a copy rearranges references, not the fields of any referenced records.

## Keep equal records in arrival order

```y,runnable
import std.sort;
type Job = { name: str, priority: long }
let jobs: [Job] = [
    { name: "send", priority: 1 },
    { name: "save", priority: 2 },
    { name: "print", priority: 1 }
]
let queue = sort.by(jobs, (a, b) => a.priority > b.priority)
for job in queue { println(job.name) }
```

```output
save
send
print
```

The comparison places higher priorities first. It needs no extra timestamp: stability is enough to preserve arrival order within a priority. Change the priority of `print` to 2 before running again. Where will it go relative to `save`?
