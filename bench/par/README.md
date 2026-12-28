# What needs a parallel primitive?

[workloads.y](workloads.y) contains the serial and original parallel
implementations. It deliberately avoids both the old `par.view2/3/4` and the
new APIs. The same source builds and runs with the compiler at `2374fda` and
the updated compiler. [prefix.y](prefix.y), [grid.y](grid.y) and
[tiled.y](tiled.y) try the replacements. All four programs check results
outside their timed bodies and exit nonzero on a discrepancy.

## Reproduce

From the repository root on Linux (choose four available physical cores):

```sh
out=$(mktemp -d)
for b in workloads grid prefix tiled; do
    ./ynew --gc=auto -o "$out/$b" "bench/par/$b.y" || exit 1
done
for i in 1 2 3 4 5; do
    for b in workloads grid prefix tiled; do
        taskset -c 4,6,8,10 "$out/$b" large >"$out/$b-$i" || exit 1
    done
done
```

`workloads` prints the name, output length, serial µs and parallel µs.
It runs 0, 1, 13 and 65,539 elements; `large` adds 4,194,307. Four out of
five input slots are zero; every fifth is `i % 61`. The large input alone
is 33,554,456 bytes, larger than this CPU's 24 MiB L3. The stencil runs
through 2,049² cells; the cubic square is capped at side 93 and BFS at
8,191 vertices of out-degree 1–7. Those last two are small problems.
`prefix` always includes the large case. `tiled` uses sides 1, 13 and 93.

## Decisions and costs

Count nonblank, noncomment lines including function headers and braces.
For a pipeline expression count just the indicated call, plus one shared
line to select the pool/chunk in `prefix.y`. Counts are **application code**,
not claims that the library work went away. The serial, prior and alternative
implementations below link to complete runnable programs above.

| Workload | Serial → original parallel → alternative (lines) | Passes, scratch and synchronization |
| --- | --- | --- |
| Inclusive prefix | `prefix` 5 → `chunks` 17 → `a.scan(0, (x, y) => x + y).collect()` 1 | Both parallel algorithms copy the output, form local prefixes, scan block totals in order, then apply offsets. Two joined ranges, one offset per block. One block needs only the copy and a pass. |
| Stable compaction | `positives` 5 → `compact` 3 → keep `filter` | Test once into private buckets, one join, concatenate survivors in input order. No per-element atomic or public scatter API. |
| Histogram | `bins` 5 → `histogram` 5 → `reduce_with` 6 | Replace one atomic per item with one private 64-bin vector per block. One range, then 64 additions per merge, left to right. |
| Stencil | `stencil` 11 → `rows` 9 → `grid.stencil` 10 | One output copy, one joined 2-D pass with four samples per cell, no halo buffer. Replace flat edge branches with `a.clamped(y - 1, x)`, or use `a.at(y - 1, x, pad)` for padding. |
| Matrix square | `square` 11 → `cells` 9 → `grid.square` 11 | Both copy, then join one 2-D pass with one dot product per output. Replace `a[y * n + k]` with `a[y][k]`. Both grid functions share the 3-line checked reshape helper. |
| Tiled square | same reference → `multiply` 20 plus device setup | One 8×8 group per tile, two 64-float scratch arrays and live lane scalars. Two group barriers per inner tile, one dispatch and wait. Guard memory, never skip edge lanes. |
| BFS | `bfs` 13 → `frontier` 19 → `mapped` 19 | Both claim unvisited vertices with CAS, collect one list per frontier vertex, join and flatten once per level. `map_to` avoids manually initializing the lists, not their storage. Compare distances, not race-dependent discovery order. |
| Merge sort | `merge_sort` 11 in both modes → `batched` 21 → `sort().collect()` 1 | Recursive and scoped versions share `merge` (13 lines), copy slices and allocate merged runs. Nested ranges run inline on a busy pool. Scopes queue leaf sorts and join once per level; no task waits for a child. Built-in sort uses one output and one scratch copy, joins chunk sorts, then merges serially. |

**Two additions.** Use `scan_exclusive` for offsets (the first output is
the initial value). Both scans preserve left-to-right order and apply the
initial value once. They regroup a pure associative operation; it need not
commute. Use `par.reduce_with` for mutable per-block state; the factory
must create independent neutral values, including for an empty input. The
combiner may mutate its left argument. The default is approximately one
block per worker. A positive chunk selects the block size; below 256 items
or with one worker the implementation uses one block. A closed or busy
pool runs a range inline. [t1092](../../test/y/native/t1092_par_prefix.y)
checks noncommutative strings, initial values, uneven and extreme chunk
sizes, pool reentry and shutdown with one and four workers.

## Measurements

Medians of five complete runs, µs, Linux x64, Intel Core i5-14600KF,
four pinned P-cores, updated compiler, default optimization and automatic
collection. All inputs, pool creation, verification and printing are outside
the timers. Result allocation, scheduler work and any intervening collections
are inside. The serial column is the serial reference immediately before the
one-worker run. The same serial implementation also runs before each
four-worker comparison. This is a shared host: the four-worker default scan
varied from 19,957 to 76,924 µs. Do not interpret small differences as wins.

| Largest case | Serial | Original, 1 / 4 workers | Alternative, 1 / 4 workers |
| --- | ---: | ---: | ---: |
| Prefix | 11,279 | 15,456 / 12,739 | scan 16,030 / 20,956; chunk 16,384: 15,211 / 14,160 |
| Compact | 9,491 | 8,181 / 7,329 | keep filter |
| Histogram | 8,636 | 20,828 / 80,858 | private 11,208 / 7,515; chunk 16,384: 12,996 / 5,189 |
| Stencil | 36,224 | 31,831 / 14,490 | clamped 88,288 / 32,636 |
| Matrix | 1,286 | 1,731 / 896 | view 2,068 / 646 |
| BFS | 194 | 598 / 1,676 | mapped 584 / 2,863 |
| Merge sort | 464,986 | 404,153 / 207,495 | scoped 608,160 / 132,252; built-in 398,224 / 175,718 |

For cheap addition prefer the serial loop unless composing ordered prefixes
is valuable. Private bins avoid severe contention on the hot bin. Clamping
buys boundary semantics, not a faster stencil. Keep a flat interior loop
when profiling calls for one. For this graph the serial queue wins. Coarse
independent sorts or a scoped merge schedule already expose parallelism;
these results do not justify a new general recursive scheduler.

### Checked indexing and allocation events

`grid.y` separately times **serial** sums on the same 2,049² values. With
the one-worker pool idle: flat 4,394 µs; after one reshape 4,747; after
5,001 reshapes 4,547. With four workers idle: 4,356 / 5,290 / 5,377.
Reshaping is outside the timed sums. In `./ynew --dump=ir-opt bench/par/grid.y`
both inner loops have one multiply and no call. The flat version has one
bounds branch, the view version three (two axes and current backing length).
There is no chain traversal. Shape checking itself costs O(rank).

```sh
for gc in auto stress never; do
    ./ynew -g --gc="$gc" -o "$out/count" bench/par/allocations.y || exit 1
    DEBUGINFOD_URLS= gdb -nx -q -batch -x bench/par/allocations.gdb "$out/count" || exit 1
done
```

On Linux x64 [the counter](allocations.gdb) breaks at allocator entry,
not a GC statistic or a slow-path retry. [The probe](allocations.y) owns
its backing array before counting and verifies the returned values.
All three modes gave these **events per measured interval**:

| Cases | Control | With reshape |
| --- | ---: | ---: |
| 1–5: flat read vs returned success, mismatch, generic, 5,000 more reshapes | 0 | 0 each |
| 6–8: escaping closure and captured cell, success / failure | 2 | 2 / 2 |
| 9–10: returned record | 1 | 1 |
| 11–12: returned array, both cases | 2 | 2 |

### One kernel on three backends

`tiled.y` checks every output against a serial dot product (absolute
tolerance 0.001; integers in the other fixtures compare exactly). For the
93² square, batch creation through wait took 5,473 / 1,931 µs on one/four
CPU workers and 774 µs on Vulkan, device 0 (NVIDIA GeForce RTX 5060 Ti).
This excludes creation of the device, upload and readback; this is f32,
not the `long` arithmetic of `grid.y`.

* **CPU:** with the Vulkan loader reporting zero devices, the native
  fixtures passed under `--gc=auto` and `--gc=stress`. Additional tiled
  checks covered sides 1, 3, 8, 9, 13, 31 and 49 with 1, 2 and 4 workers.
* **Vulkan:** `spirv-val --target-env vulkan1.1` accepted 14 modules.
  The native fixtures separately dispatched on the NVIDIA device.
* **WebGPU:** Chromium reported an NVIDIA Blackwell adapter, not a fallback.
  Shader compilation reported no messages. Instrumenting actual
  `dispatchWorkgroups` calls gave 9 / 5 / 2 / 3 for
  [t1034](../../test/y/native/t1034_gpu.y),
  [t1070](../../test/y/native/t1070_gpu_control_flow.y),
  [t1101](../../test/y/native/t1101_gpu_workgroup.y) and `tiled.y`,
  respectively. The fixtures matched their stdout, including the 3-D
  partial groups and the second dispatch after a batch barrier.
