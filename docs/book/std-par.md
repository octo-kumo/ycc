# std.par — Split CPU work

Use a worker pool for repeated, independent CPU work. A parallel version must give the right result regardless of which worker reaches an index first. Begin with a serial version and compare outputs before measuring time.

## Give each worker its own slots

```y,native
import std.par;
let squares = [0, 0, 0, 0]
par.each(0, squares.length, i => {
    squares[i] = i * i;
})
println(squares)
```

```output
[0, 1, 4, 9]
```

The range is half-open. Each output position is written once and the array never grows during the loop. `each` returns when the work is complete. A shared `squares += value` would instead mutate one shared length and lose the index ordering.

## Reuse a pool

```y,native
import std.par;
def work() -> void {
    let p = par.pool(2)
    defer p.close()
    let data = [1, 2, 3]
    p.for_range(0, data.length, i => { data[i] *= 2; })
    p.for_range(0, data.length, i => { data[i] += 1; })
    println(data)
}
work()
```

```output
[3, 5, 7]
```

The second phase begins after doubling finishes. The two passes share a pool, not unfinished iterations. `par.pool(0)` selects a size automatically. `par.threads()` reports usable logical CPU capacity. Avoid creating a new pool for each element.

## Address a rectangular grid

```y,native
import std.par;
let cells = [10, 11, 12, 20, 21, 22]
let grid = par.view2(cells, 2, 3)
println(grid.get(1, 2))
grid.set(0, 0, 99)
println(cells[0])
```

```output
22
99
```

A view is not a copy. It describes two rows of three and addresses them as `(row, column)`. Supply dimensions consistent with the backing length. `clamped` chooses an edge cell outside the rectangle, while `at` takes a padding value. For work distribution, distinguish `p.for_2d(width, height, f)` from the view constructor's height-first order.

## Add a depth coordinate

```y,native
import std.par;
let data = [10, 11, 12, 13, 20, 21, 22, 23]
let volume = par.view3(data, 2, 2, 2)
println(volume.get(1, 0, 1))
```

```output
21
```

The first argument to `get` selects a plane. Each plane contains two rows of two values. Skip the first four values to reach plane 1. Stay on row 0, then move one column right. No third array was allocated.

## Give each item several channels

```y,native
import std.par;
let values = [10, 11, 20, 21, 30, 31]
let samples = par.view4(values, 1, 3, 1, 2)
println(samples.get(0, 2, 0, 1))
```

```output
31
```

Read the dimensions as item count, channel count, height and width. Channel 2 starts at index four and the desired column is one. A layout that stores neighboring channels of one pixel side by side would require a different indexing rule. A view does not rearrange the elements.

## Fill a rectangle

```y,native
import std.par;
let cells = [0, 0, 0, 0, 0, 0]
let grid = par.view2(cells, 2, 3)
par.for_2d(3, 2, (x, y) => {
    grid.set(y, x, 10 * y + x);
})
println(cells)
```

```output
[0, 1, 2, 10, 11, 12]
```

Trace the last cell: the scheduler supplies `x = 2` and `y = 1`. The view takes row 1 and column 2. That is offset `1 * 3 + 2` in the flat array. Testing with a non-square rectangle makes a width/height mix-up easier to see.

## Choose a boundary condition

```y,native
import std.par;
let grid = par.view2([10, 20, 30, 40], 2, 2)
println(grid.at(-1, 1, 0))
println(grid.clamped(-1, 1))
```

```output
0
20
```

The sample is just above the top-right cell. One policy gives a constant padding value. The other repeats the closest edge. Clamping assumes a nonempty rectangle. For more axes, `view3` takes depth, height and width; `view4` takes batch, channel, height and width. In each case the last coordinate changes fastest.

## Collect a parallel transformation

```y,native
import std.par;
let data = [1, 2, 3, 4]
let doubled = par.arr(data).map(x => 2 * x)
println(doubled.collect())
```

```output
[2, 4, 6, 8]
```

The stages do their work eagerly. `collect` obtains the resulting array. Choose `map_to` when the element type changes. Keep callback effects independent: a visible order of messages from inside a callback is not the result order.

## Change element type

```y,native
import std.par;
let words = par.arr(["dot", "dash"])
let sizes = par.map_to<str, long>(words, s => s.length)
println(sizes.collect())
```

```output
[3, 4]
```

The two type arguments say “take strings, produce integers”. This prints `[3, 4]`. `map_to` is a module function rather than a receiver method. `collect` gives you the underlying array of the result, not another copy.

## Keep selected elements

```y,native
import std.par;
let data = [7, 2, 8, 5]
let selected = par.arr(data).filter(x => x > 4)
println(selected.collect())
```

```output
[7, 8, 5]
```

Filtering preserves encounter order. Do not depend on callbacks themselves running in that order. Call `selected.sort().collect()` for ascending results or `sort_by` with a signed comparator for a custom order.

## Collect a sorted copy

```y,native
import std.par;
let data = par.arr([7, 2, 6])
let sorted = data.sort()
println(sorted.collect())
println(data.collect())
```

```output
[2, 6, 7]
[7, 2, 6]
```

The sorted pipeline has its own result. The original still visits the items in input order. For records use `sort_by` with a **signed** comparator, unlike the Boolean comparison in [std.sort](std-sort.md). The `par_msort` template in the API is an implementation helper that needs a temporary buffer. `sort` arranges that storage for you.

## Reverse the comparison

```y,native
import std.par;
let readings = par.arr([3, 9, 1, 3])
let high_first = readings.sort_by((a, b) => {
    if a > b { -1 } else if a < b { 1 } else { 0 }
})
println(high_first.collect())
```

```output
[9, 3, 3, 1]
```

A negative result puts the first argument earlier. Zero represents a tie. Avoid writing `b - a` as a shortcut for this rule: the subtraction can overflow before its sign is tested.

## Reduce partial results

```y,native
import std.par;
let values = [1, 2, 3, 4]
println(par.arr(values).reduce(0, (a, b) => a + b))
```

```output
10
```

Use a neutral initial value and a combination that tolerates grouping. Zero is neutral for addition. Subtraction is order-sensitive. Even floating addition can round differently under regrouping. `reduce_to` separates the per-item step from combining partial accumulators.

## Choose a different accumulator

Count the bytes in all strings without first collecting an array of lengths.

```y,native
import std.par;
let words = par.arr(["dot", "dash"])
let total = par.reduce_to<str, long>(
    words, 0, (n, s) => n + s.length, (a, b) => a + b
)
println(total)
```

```output
7
```

The first callback adds **one string** to a running count. The second joins **two counts**. Here a partial count of 3 and another of 4 would give 7, the same as scanning both strings in one worker. The empty input must give 0. The current implementation uses `par_scalar_seed` to decide whether the initial value can safely start several partial reductions. An array or record used as a mutable accumulator would be shared, so that case uses a sequential reduction.

## Choose task granularity

Use `with_chunk` or `run_chunks` to amortize scheduling over a group of indices. Tiny chunks add coordination overhead; one enormous chunk can leave workers idle. For a few distinct operations rather than a range, `p.scope` supplies a scope whose `spawn` tasks finish before the scope returns. A four-item example teaches the interface, not the performance crossover.

## Process one interval per callback

```y,native
import std.par;
let pool = par.default_pool()
let results = [0, 0, 0, 0, 0]
pool.run_chunks(0, results.length, 2, (start, end) => {
    for i in start..end { results[i] = i + 10 }
})
println(results)
```

```output
[10, 11, 12, 13, 14]
```

The callback receives **bounds**, not an index and a count. The last interval can be shorter than the hint. Use `end` even when a full chunk would go past the last element. This program borrows the process-wide pool. It need not close it. `par.threads()` reports the usable processor count, not the number of chunks or a guarantee that workers will finish in order.

## Pick a pool for a pipeline

```y,native
import std.par;
def run() -> void {
    let workers = par.pool(2)
    defer workers.close()
    let data = par.arr([1, 2, 3, 4]).with_pool(workers)
    let plus_one = data.with_chunk(2).map(n => n + 1)
    println(plus_one.collect())
}
run()
```

```output
[2, 3, 4, 5]
```

The configuration travels with the parallel array. A chunk size is a scheduling choice, not a change to the result. `par.default_pool()` gives the shared pool; the caller here owns and closes only the pool it explicitly created.

## Wait for unrelated tasks

```y,native
import std.par;
let results = [0, 0]
par.scope(s => {
    s.spawn(() => { results[0] = 6 * 7; })
    s.spawn(() => { results[1] = "abc".length; })
})
println(results)
```

```output
[42, 3]
```

The scope queues the tasks and waits for them before returning. Read the results **after** the scope. In particular, do not queue one task and then wait for it inside the scope body. The pool only starts draining the queue after the body returns.
