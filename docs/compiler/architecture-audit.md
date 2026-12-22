# Y compiler architecture audit

**Revision `1c4438b` · 22 December 2026 · Linux x86-64**

**I would block a release on the first two findings.** The default lifetime checker accepts a program whose heap consumption grows by 32 bytes per iteration. Under `--std=source`, the project cache can produce a different answer from a clean build of identical inputs. Both failures arise because the compiler discards information at a phase boundary. Reorganizing files alone would leave both intact.

| Priority | Failure | First change | Evidence |
|---|---|---|---|
| P0 | A generic instantiation borrows another's allocation facts | Give checked expressions per-instance identity | Reordering one call switches acceptance to error Y103 |
| P0 | A warm build silently uses a stale default argument | Include consumed std interfaces in package keys | Same edited sources print 2 warm and 8 clean |
| P1 | A valid call graph crashes the compiler | Use an explicit stack for escape summaries | SIGSEGV during `check` with 8,000 functions |
| P1 | The optimizer deletes a live register definition | Fix use/def tests and generate operand accessors | Two IR counterexamples in both modes |
| P1 | The documented clean bootstrap fails | Ship the seed or change the bootstrap contract | `make cycc` fails in a Git archive |
| P2 | Machine-specific size policy runs on every target | Restrict immediate push/pop to x64 | 23 of 42 non-x64 outputs grew |
| P2 | Linking and capture discovery repeatedly scan whole tables | Queue reachable bodies and index bindings | Two large synthetic compiles took about half the time in a prototype |
| P2 | Compiler memory and implicit state scale poorly | Give each pass ownership and a release point | 2.26 GiB peak RSS compiling 2.59 MiB of expanded Y |

Run [audit-probes.py](audit-probes.py) with `python3 docs/compiler/audit-probes.py` from a built Linux checkout. It uses the local `ynew`, temporary files, Python 3 and a stack hard limit of at least 32 MiB. It reports observations, including the expected crash of a child compiler at this revision. It leaves the checkout and comparison compiler alone. Timings below came from separate paired runs. The script reproduces the stock workloads.

## 1. A source coordinate is a bad expression ID

The [memory contract](modes.md#--gc-regions-and-the-heap-report) says unproved repeated allocation is an error by default. Try this with `ynew check`, `ynew --dump=lifetime` and `ynew run`.

```y
def twice<T>(x: T) -> T { x + x }
let x = "hi"
let n = twice(5)
let start = heap_used()
for i in 0..100000 { x = twice("a") }
let used = heap_used() - start
println(n, " ", x, " ", used)
```

| Position of `let n = twice(5)` | Default check | 100,000 iterations | 1,000,000 iterations |
|---|---|---|---|
| Before `let start` | Accepted | `10 aa 3200000` | `10 aa 32000000` |
| Immediately before `println` | Y103 at the call in the loop | Rejected | Rejected |

The program needs only the last two-character string. The numeric call is pure and outside the measured interval in both cases. The lifetime dump in the first case misses the allocation inside `twice` entirely. In the second it attributes allocation to both calls. The million-iteration result with the numeric call first also reproduced with `--std=source`.

The [type table](../../src/y/types.y#L1926) indexes the first type seen for a line, column and node kind. All specializations of `x + x` have those same three values. [lifetime.y](../../src/y/lifetime.y#L38) looks up that type and [decides whether the expression allocates](../../src/y/lifetime.y#L202). Integer addition and string concatenation give opposite answers. The checker already handles the same identity problem for [inferred returns](../../src/y/types.y#L5675).

Assign an expression ID within each specialization and preserve it through lowering. Record the checked type and allocating conversions by that ID. Keep source spans for diagnostics. Audit `heap_alloc`, [lambda names](../../src/y/lifetime.y#L84) and the escape and lint consumers of `heap_type` together. A last-write-wins table would just reverse the bug. Until the migration is complete, treat conflicting allocation facts conservatively.

**Regression test**

Put both orders in the default-mode lifetime suite. Require both to reject, or demonstrate bounded heap growth under a valid reclamation strategy. Also assert that an integer-only loop remains accepted when a string specialization exists elsewhere. Exercise implicit conversions and generic callbacks at shared spans.

## 2. Cached objects can contain the wrong program

In a temporary project the library calls `zlib.adler32(b"") + x` and the executable calls the library with `1`. I copied `src/y/std/zlib.y` into the temporary working directory and changed just the default `adler: long = 1` to `7`. All three builds used `build --offline --build-plan --std=source`.

| Build | Package decision | Reported object key | Executable output |
|---|---|---|---:|
| Original | Miss | `613584227-893931660` | 2 |
| Edited default | Hit | `613584227-893931660` | 2 |
| Same edit, empty build directory | Miss | `613584227-893931660` | 8 |

[build_key](../../src/y/ycc.y#L1164) hashes std module names and dependency package interfaces. It omits the consumed std interfaces. The driver has already [loaded those units](../../src/y/ycc.y#L1495). The caller embeds the default argument, so relinking the edited library cannot repair the old call. This is a demonstrated failure in source-std builds. I did not reproduce it with an unchanged packed std.

Pass the resolved std units into the same key builder used by the parent and workers. Hash each visible module name and [`unit_iface`](../../src/y/native.y#L13483) in deterministic order. The [existing interface codec](../../src/y/unit_codec.y#L47) covers defaults, types, symbols and effects. Include the contents of consumed generic templates if specialization reads their bodies. Changing just the `--std` flag in the key misses edits within source mode.

**Regression test**

In the package suite, compare an incremental executable against a clean one after changing a default, an exported type and an allocation summary. A private body edit with an unchanged interface should keep the importer cached. Cover both serial and worker builds.

There is a smaller diagnostic problem at the same boundary. A library containing an unused local warned once on a cold build. An identical warm build and a warm `--warnings=all` build both omitted it. [Cache hits](../../src/y/ycc.y#L1549) only replay transient worker warnings. Store structured diagnostics with the object or re-lint on demand if build diagnostics should be reproducible.

## 3. Escape analysis consumes the compiler's call stack

Generate `def f0(x: long) -> long { x }` and 7,999 more definitions, each calling its predecessor. Print `f7999(1)`. The program has 317,790 bytes and 120,005 tokens. Only declaration order varies.

| Order | 8 MiB compiler stack | 32 MiB compiler stack |
|---|---|---|
| Callee first, f0 to f7999 | Pass | Pass |
| Caller first, f7999 to f0 | SIGSEGV in `check` and compile | Pass |

A debug self-build under GDB repeated `ev_call → fx_need → fx_make → fx_of_def → es_run → ev → ev_node`. [fx_need](../../src/y/escape.y#L1105) recursively computes unseen callees. [summarise](../../src/y/escape.y#L1141) has a queue and a work budget, but the initial recursive descent runs before that budget can help. No generated program had to execute.

Discover call edges iteratively, process strongly connected components in dependency order, then reuse the existing caller queue for changes within cycles. A smaller first patch can use an explicit DFS stack with enter and finish states. Keep the conservative non-convergence fallback. Test both declaration orders and a long cycle under an 8 MiB stack. Raising the stack limit only moves the failure threshold.

## 4. The peephole optimizer guesses which values are dead

[overwrites_rax](../../src/y/optimize.y#L106) authorizes [load/push fusion](../../src/y/optimize.y#L175). These two valid IR fragments both lose the load into RAX in speed and size mode. The probe invokes the real optimizer on eight-word instructions. Here is the first case in assembly notation.

```asm
mov $42, %rax
push %rax
xor %rcx, %rax
pop %rdx
ret
```

The optimizer emits `push $42` in place of the first two instructions. XOR reads the old destination. With incoming RAX = 0 and RCX = 1, the original returns 43 and the rewrite returns 1. The second case substitutes `mov $7, %rcx` for XOR. [MOV_I_R](../../src/y/ir_schema.y#L47) stores its destination at word +2. The helper reads +6, normally zero padding, which [also encodes RAX](../../src/y/ir.y#L21). The returned 42 is lost again.

The optimizer produced both incorrect rewrites. I did not establish a source-level Y program that generates those exact instruction sequences. The numerical results above follow from instruction semantics.

First reject fusion unless the following instruction fully overwrites RAX without reading it, including address operands. Check register widths and model two-address operations. Then extend [the IR schema](../../src/y/ir_schema.y) and [generator](../../src/y/ir_forms.y) with operand positions, reads, writes and flag effects. Preserve the compact wire format. Add both cases to [test_optimize.y](../../test/y/ycc/test_optimize.y) and compare live registers, flags and stack before and after rewrites over varied initial states.

## 5. The documented GCC bootstrap is absent from Git

[README](../../README.md#quick-start) and [PORTING](../../PORTING.md) advertise a source bootstrap. `git ls-files bootstrap` returned zero files. [The ignore rule](../../.gitignore#L60) excludes both generated files. In a fresh directory populated with `git archive HEAD`, `make cycc` failed with `No rule to make target 'bootstrap/ycc.c'`. The local checkout has a 12 MiB seed, which hides the failure. [CI](../../tools/ci-bootstrap.sh#L4) downloads a prior compiler release to regenerate it.

To keep the advertised guarantee, track the generated seed and its manifest at bootstrap checkpoints, explicitly allow those two files, and build a Git archive offline in CI before downloading a release. Otherwise publish a versioned seed alongside the source archive and document the prior-compiler prerequisite for Git users. Test the exact artifact users receive.

## 6. The shared IR carries x86 costs into other backends

The shared representation is a useful compact format. Its [register numbering](../../src/y/ir.y#L17), flags and stack operations follow x86 conventions. AArch64 [maps stack registers](../../src/y/enc_a64.y#L39) and Wasm [models registers, flags and a linear-memory stack](../../src/y/wasm_lower.y#L1). Yet [link_units](../../src/y/native.y#L11637) applies one optimization policy before those lowerings. One rule [replaces a small immediate move with push/pop](../../src/y/optimize.y#L295) based on x86 instruction lengths.

I compiled all 21 `bench/y/*.y` files with `--gc=auto` in speed and size modes for each target. Then I rebuilt a temporary compiler with only that rule disabled and repeated the comparison. Figures are total executable or raw module bytes. The counts compare each size build with its own speed build.

| Target | Speed | Size | Larger in size mode | Size without rule | Larger without rule |
|---|---:|---:|---:|---:|---:|
| x86-64 Linux | 193,263 | 190,346 | 0/21 | 192,195 | 0/21 |
| AArch64 Linux | 941,495 | 939,767 | 12/21 | 932,479 | 0/21 |
| Wasm | 2,528,015 | 2,493,317 | 11/21 | 2,462,343 | 0/21 |

The aggregate shrank on every target even while a majority of individual non-x64 programs grew. Removing the rule saved another 7,288 bytes on AArch64 and 30,974 on Wasm, and cost 1,849 on x64. This measures file size only. These alternative outputs have not passed a full target execution matrix.

Keep this rule on x64. Pass an explicit target cost policy into the optimizer and separate correctness-preserving simplifications from target-dependent choices. Track per-program regressions alongside totals. Require the existing semantic oracle plus AArch64 execution before shipping. A new backend IR can wait until a concrete lowering needs it.

## 7. Two costly scans have small, measurable fixes

The two workloads isolate different compiler paths. One has a chain of simple typed functions in callee-first order. The other has a single function with `let a0 = x`, then `let a1 = a0 + 1` and so on. The table gives median milliseconds over five alternating pairs using `--time --warnings=none` and a 32 MiB stack for both compilers. The phases are broader than the functions under investigation.

| Workload | Count | Phase | Stock | Prototype | Total stock | Total prototype |
|---|---:|---|---:|---:|---:|---:|
| Chain | 2,000 | asm_parts | 13.59 | 4.43 | 41.07 | 35.63 |
| Chain | 4,000 | asm_parts | 44.91 | 7.74 | 102.87 | 65.63 |
| Chain | 8,000 | asm_parts | 162.42 | 15.38 | 281.34 | 136.88 |
| Locals | 2,000 | emit_fns | 10.33 | 5.45 | 21.98 | 13.94 |
| Locals | 4,000 | emit_fns | 34.53 | 14.01 | 53.72 | 31.36 |
| Locals | 8,000 | emit_fns | 134.92 | 46.79 | 168.34 | 80.58 |

The tree shaker [shake_keep](../../src/y/native.y#L1391) marks scanned nodes but still sweeps the entire array until there is no change. If each edge points backward, each sweep discovers only one more reachable function. Reversing declarations alone lowered the stock 8,000-function `asm_parts` time from 162.42 to 16.14 ms. The prototype seeded a queue with the initial keep set, marked each referenced or fallthrough successor at enqueue time and left final output in original order. The reversed control measured 16.39 ms with the prototype. The improvement is specific to unfavorable order.

For captures, [fn_captures](../../src/y/native.y#L3164) linearly searches all bound names for each read. The prototype switched to the existing `namemap_build` and `namemap_get` for more than 128 bindings. That threshold was experimental. Growth is still superlinear. [box_bound](../../src/y/native.y#L3544) also searches back to the frame for every new binding. Measure it next and replace frame-marker scans with per-function sets if confirmed.

Both changes were in one temporary compiler. Executables matched stock byte for byte at all nine combinations of three sizes and three shapes, including the reversed control. A self-compile of the original sources also matched. These synthetic results do not estimate an average speedup on real projects. Land the changes separately, compare the normal corpus and benchmark time and RSS on small functions as well.

## 8. The pass map understates ownership and memory costs

There are 58,788 physical lines in the 82 direct `src/y/*.y` files, excluding subdirectories and generated expansions. `native.y`, `types.y` and `lint.y` contain 41.4% of them. The useful criticism is which facts those files have to reconstruct.

* **No authoritative checked expression travels through the whole pipeline.** [compile_unit](../../src/y/native.y#L10504) checks a block and then depends on side tables. [escape.ety](../../src/y/escape.y#L98) estimates which types can carry references. [native.infer_go](../../src/y/native.y#L2645) reconstructs types for emission. Its callers include [array fusion](../../src/y/native.y#L5537) and [return inference](../../src/y/native.y#L9754). Make the checked unit own expression types, chosen callees, conversions and bindings. Migrate lifetime analysis first. Compare the emitter's answers against the checked facts in tests and give synthesized nodes explicit types.
* **Function boundaries rely on manual global restoration.** `native.y` has 631 column-zero `def` lines and 54 column-zero `let` lines. [emit_one_fn](../../src/y/native.y#L9562) saves and restores 13 `prev_*` values around nested emission. Move loop labels, bounds, region markers and frame accounting into a fresh function context. Test closures inside loops with early returns, region cleanup and defer. Then extract independent compression routines and the linker from the 13,875-line file. File count alone is a poor success metric.
* **Memory is a first-class design constraint.** The [entry region](../../src/y/ycc.y#L2697) lasts until process exit. Five default self-compiles had a median compiler-reported time of 1,437 ms and median peak RSS of 2,369,368 KiB, about 894 resident bytes per expanded source byte on this input. The expanded input was 2,712,463 bytes, with 630,313 tokens and a 2,049,228-byte output. Five `check` runs alone peaked at a median 1,208,144 KiB and took 0.84 s. Eliminating all backend allocation would still leave an expensive checker.

| Selected self-build phase | Median ms | Reported heap delta, KiB |
|---|---:|---:|
| Resolve | 152.8 | 341,643 |
| Rename | 215.3 | 289,952 |
| Type check | 113.2 | 144,724 |
| Escape and lifetime | 205.8 | 173,511 |
| Emit functions | 291.9 | 618,251 |
| Assemble | 153.2 | 312,617 |
| Whole compile | 1,437.4 | 2,394,554 |

[Phase counters](../../src/y/native.y#L10033) measure changes in `heap_used()`. GNU time measures peak RSS separately. These numbers do not establish a leak or tell us exactly which objects remain live. Function emission alone accounts for 25.8% of the reported heap delta. Start by counting bytes in retained bodies, temporary buffers, source copies and type tables. Give emission a per-function scratch region, retaining just completed IR, constants and debug metadata. Then measure whether resolving and renaming can share text and symbol storage. As a first milestone, aim to reduce self-build peak RSS by 20% to about 1.81 GiB while keeping emitted bytes identical and normal benchmarks within noise.

## What the test gates actually establish

I used an Intel Core i5-14600KF on Linux x86-64. Timings are local observations on a shared host. Run the following from a checkout with a seed and a built compiler. Repeat the two GNU time commands five times for the medians. I used a separate copy for `make check` because it clears `_check`.

```sh
sha256sum ynew ycc refs/ycc.ref
work=$(mktemp -d)
/usr/bin/time -f '%e sec %M KiB' ./ynew --time src/y/ycc.y -o "$work/self"
/usr/bin/time -f '%e sec %M KiB' ./ynew check src/y/ycc.y
PATH=/usr/bin:$PATH NODE=/usr/bin/node make check </dev/null
PATH=/usr/bin:$PATH make semantic-oracle
make bench
make bench-project
```

* The seed reproduced the packed compiler. All 15 fast suites passed with Node 22.23.1 in `make check` (score 99.91), reporting 1,538 passes and two skipped legacy fixtures. The first run picked up a `node` wrapper for Bun 1.4.5 and failed two web checks. The host rerun also cleared sandbox failures in network, process and audio fixtures.
* `ynew`, `ycc` and `refs/ycc.ref` had identical SHA-256 digests beginning `996ba2db352ec146`. The 924-program comparison found zero differences. `make bench` scored 102.18, within the project's ±2.5 noise band. This comparison cannot establish correctness or a performance gain.
* The independent [semantic oracle](../../tools/semantic-oracle.py) passed 442 cases in each of eight combinations of native/web, speed/size and packed/source std, seed 1729. It uses `--gc=auto`. Extend its coverage with transformations that should preserve behavior, especially generic call order and warm versus clean builds.
* `make bench-project` reported 42.3 ms cold and 24.0 ms warm over five rounds. [The benchmark](../../src/tools/ytest/ydev.y#L357) checks the same 452-byte application twice without an intervening source edit. Add an interface-change round and compare its result to a new build directory.

## Recommended sequence

Add the two failing semantic regressions first, fix expression identity and cache inputs, then address stack exhaustion, optimizer legality and the source bootstrap. The queue, binding index and target-specific size rule can each ship independently after parity tests. Use the new checked unit to retire duplicate inference paths incrementally. Preserve the schema generators, phase dumps, independent oracle and byte-for-byte bootstrap checks throughout.
