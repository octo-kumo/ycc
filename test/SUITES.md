# Test suites

Run from the checkout root. `make fixture MATCH=json` filters native fixtures.
`make dev SUITES="native ycc"` uses the current native compiler in every role;
it does not compare the C seed. `make test`, `make test-slow` and `make test-all`
run the fast group, slow group or both. `make test-fast` compares the seed
with current native builds without creating or requiring `refs/`. Independent
fixtures run once per distinct compiler path; explicit parity checks still run
both sides. `./ytest list` lists current suites.
`web-browser` and `scene` run separately. See [PORTING.md](../PORTING.md) for clean builds
and the release gate.

## Comparing compilers on Linux x86-64

`make compare` (also `make bench`) compares `BASE=refs/ycc.ref` with
`NEW=./ynew`. `MATCH=arrays` selects benchmark names by substring;
`FILES="bench/y/hello.y"` selects explicit runnable sources. Only use trusted
inputs: these commands compile and execute them. `BENCH_SELF=0` omits the
compiler workload. `make compare-test` checks the statistics and CLI.

* **Quick** (default): cold standalone builds, runtime, CPU, binary size and
  code inspection. Cold means no compiler image cache, not a cold OS page
  cache. Older references without `--no-cache` get an unusable cache root.
  Self-compilation uses `--gc=never`, other workloads `--gc=auto`.
* **Calibrate**: `make compare MODE=calibrate MATCH=hello` compares NEW with
  itself. Apparent wins or regressions here measure noise, not improvements.
* **Full**: `make compare MODE=full BASE=./ynew MATCH=hello` also compares
  the selected corpus, checks a warm image hit against the cold executable,
  measures peak RSS with GNU time and counts instructions with Valgrind
  (Cachegrind and Callgrind). Without a filter it runs the whole corpus and
  isolated cold/unchanged/edit sequences, validating project build plans and
  outputs. Pre-cache compilers cannot provide warm or project measurements;
  use quick mode or choose a compatible `BASE`. Missing required measurements
  return nonzero, as do unexpected behavior changes. Performance differences
  alone are not correctness failures.
* **History**: `make compare MODE=history MATCH=hello` lists complete runs
  with compiler and source hashes. Compare like inputs and environments.
  Source hashes cover the entry file, not imported files.

Each wall-time row has two discarded pilot pairs, then an even sample count
(minimum `ROUNDS`, 6 by default and at least 6; maximum requested 200).
Pilot cost and jitter set the extra sampling budget. Each two-pair block
randomly starts AB or BA and reverses order for the next pair. `BENCH_SEED`
sets the random seed. Project comparisons pair whole edit sequences, without
pilots. Times include process startup; use longer workloads for small effects.
The two columns show medians. The delta is the median of paired `(new-base)/base`
changes. Positive means more. The nonparametric 95% interval uses a two-sided
sign test, assuming independent pairs. It is per row, not corrected for multiple
comparisons. Repeat interesting findings on an idle machine. CPU, memory, pass
and size observations do not receive statistical verdicts.

`_check/compare/<run>/` stores the manifest, inputs, raw pairs (first side
0 = base), metrics and completion status. `fn:` rows compare function bytes
in `-g` ELFs; relocation changes can also cause differences. `asm_` rows count
static assembly patterns, not executed operations or eliminated checks.
`pass:` rows are single diagnostic `--time` observations. Full runs additionally
probe `memstat` in separate copies of `bench/y` programs; last-GC live bytes
are zero before the first collection. The original binaries are timed without
instrumentation. Timing compares stdout and stderr and checks adjacent `.expected`
and `.stdin` when present. Only numeric stopwatch fields in `fmath` and `tmath`
are normalized; their computed results still have to agree.

`make corpus-diff` reports diagnostic, code and behavioral differences. Matching
output is evidence for one input only. Network peers require the net suite;
changed self images get a smoke compile, not a substitute for the bootstrap.
`make check` also requires the fast suites, bootstrap parity and instruction
profiles, and fails on unexpected corpus changes or incomplete comparisons.

## Focused checks

`make dev SUITES=ycc-units` runs `src/y/test/*.y` in parallel with
the current compiler's `test` command. `UNIT_MEM_KB` sets the per-executable
cap in the suite (default 1.5 GiB). Use `./ynew test` for the assertion
summary, or `./ynew test --filter escaped_span` for one scope. Helpers
belong in `src/y/test/support/`, outside automatic discovery.

| Command | Coverage and extra dependencies |
|---|---|
| `make cli-streams` | Check stdout, stderr, JSON diagnostics and status separately. |
| `make semantic-oracle` | Compare generated programs with a bigint model on native and web targets (Bun). |
| `make audit-probes` | [Compiler regression probes](../docs/compiler/architecture-audit.md); `PROBES="cache stack"` selects a subset. |
| `make web-fuzz` | Compare native and WebAssembly register and memory results (Bun). Pass `SEEDS="11 12"` to replay. |
| `make c-bootstrap-test` | Compare generated C with native Y on the bootstrap subset; `make c-bootstrap-smoke` also uses the generated compiler. |
| `make harden-test` | Native build modes, project isolation, mappings, overflow and threaded GC on Linux x86-64. Requires binutils; GDB and QEMU add checks. |
| `make pe-test pe-cycc` | Run on the Windows guest, not Wine. `YTIMEOUT_SCALE` scales the per-program compiler limits on both sides of `pe-cycc`. See [target notes](../docs/TARGETS.md). |

## Suite index

| suite | what it pins |
|---|---|
| port | every Y file under `test/y/` and `src/y/test/` compiles to identical bytes under `cycc` and the reference, with the same warnings |
| pe-port | the same for `--target=win`, with and without `-g` |
| ffi | build native libraries and clients with no tools on PATH; verify ELF, PE and AArch64 images, C header and ABI against independent C fixtures, threaded callbacks, close/reload, C seed parity and diagnostics. Set `Y_AARCH64_SYSROOT` for a glibc sysroot and `qemu-aarch64` round trip. The Windows fixtures run the same Y client against a DLL and the system C runtime. |
| native | `test/y/native/t*` (stdout, exit, warning markers) and `e*` (rejection messages) |
| lifetime | what `--gc=never` accepts and rejects and that the default links a collector exactly where it rejects, callbacks and overloads across packages, allocation in generic specializations in both call orders, temporary loops/functions, recursive scratch, allocating conditions, callbacks, escaping values, explicit opt-in and large regions under a 64 MiB cap; strings freed by their owner, the same fixtures under `--gc=poison`, and 80 programs of `ytest fuzz --own` |
| native-examples | every `test/y/examples/*.y` the built compiler accepts prints what the reference prints |
| examples, audit, loops, comprehensive | the regression corpora and the inline edge cases |
| ycc-units, ycc | `src/y/test/` compiler units; IR equivalence and register liveness, target policies, 8,000-function chains in both orders on an 8 MiB stack, one-liners, warnings, driver failures; hosted examples including Paint's `--no-raw` build, headless input replay and rejection of a one-byte change to the decoded demo |
| fixpoint | three self-compiles byte-identical; `src/y` and `src/y/std` warning-free |
| debug, link, pkg | `-g` output; the std pack, `ycc build` and `vendor` over real projects, std interface and generic cache invalidation, warning replay |
| pack | `ycc --pack`: a packed ELF runs like the plain one (stdout, exit, argv, environment); all codecs round-trip PE images, with Windows execution covered by `test/pe/pack.y`; `cycc` and `ycc` pack ordinary programs byte-identically; each packs a compiler that compiles the same bytes from an empty directory (the seed can retain a compressed std pack); rejected inputs and flag combinations; the packed-size ratchet (`test/pack/sizes.txt`) |
| stdin-eof, net | stdin/EOF; loopback HTTP/TCP, DNS and TLS |
| gui | `std.ui` window input, rendering parity, allocation and thread stress in `test/ui`, plus cross-target builds of `examples/ui`; `GUI_DISPLAY` reuses an X server and `GUI_WAYLAND_DISPLAY` enables native SDL2 software and GPU window tests on a test compositor socket |
| scene (by hand) | `make dev SUITES=scene`: run [test/scene](scene), including vertex colors, pose baking, [PBR maps](scene/maps.y), [sky](scene/sky.y), [lens and atmosphere](scene/optics.y), shadows, bounce, blending and UI, and capture the [study](../examples/scene/main.y) on Linux x86-64. Use `GFX_BACKEND=auto` to compare both real [graphics backends](../docs/book/std-gfx.md) and test profile caching. Run with `GFX_BACKEND=gles` then `GFX_BACKEND=vulkan` to pin each backend without profiling; raw GLES interop always needs EGL/GLES 3. Uses `xvfb-run`, `xauth` and `xdotool` on private displays. Missing drivers and tools fail rather than skipping; geometry, camera, asset decoding and simulated input fixtures stay in `native`. |
| aarch64 | Linux AArch64 fixtures, packed operation and compiler parity under `qemu-aarch64` |
| lsp | the server's fixtures under both compilers, `ytest check-refs`, `ytest check-names`, formatter idempotence |
| math | `test/math/ulp_table.txt` within 1 ulp, every answer in it correctly rounded (`ytest math-table`, against `mref.y`'s 320-bit references), the kernel tables the fit (`math-fit`), the assembly kernels what their generators write (`math-gen`), plus the threshold and repetition audits |
| coverage | every diagnostic and manual section has a checked test (`test/COVERAGE.md`) |
| obf | `--ob`: the one full level runs like the plain build; same seed is byte-identical, different seeds differ; the marker and fixed magic are absent from the file; a flipped image byte is refused; the key path is not plaintext; `--ob-map` is outside the binary; gdb cannot start a full build; threads and fork survive the lazy loader (t907/t908); the bytecode call bridge handles recursion and four stack arguments (t909); two calls in one expression drop their argument windows from the virtual stack (t911); setcc/movzbq stay in bytecode (t910); SSE arithmetic, float compares and integer division stay in bytecode (t912); a literal longer than two pages reads correctly through the lazy pages (t913); a sealed PE runs on the Windows machine (`test/pe/obfseal.y`, `pe-fixtures`); the bytecode is per-function xored; bytecode helpers match the plain build and `cycc`; the refusal matrix; `--ob-report` (`src/tools/ytest/su_obf.y`) |
| web-smoke | Bun host, emitted sites and modules, argv/environment, exit status, rejected flags, host self-test, web fixtures and compiler parity |
| web | native corpus on the Bun host (`.expected.web` and `.skip.web` overrides), web ABI, audio and compiler self-host checks |
| web-browser (by hand) | `make web-browser`: site, manifest, launcher, bundled files and Bun host tests. Browser scenarios exercise console, persistence, audio and page APIs in headless Chromium (`WEB_BROWSER`) and optionally Firefox (`FIREFOX`). |
| gc | large objects in automatic regions must fit in 96 MiB under GC stress, two threads of 300k allocations must run in 64 MiB (`test/y/native/t385_gc_threads_alloc.y`), checked `--gc=never` rejects that workload, and two threads of 20k run under `--gc=stress` (a cycle at every allocation, `test/y/native/t389_gc_stress_threads.y`) |
| kernel | `test/kernel/`: each fixture built with both engines (`--target=kernel`), images compared, booted under qemu, serial output and exit status checked (`src/tools/ytest/su_kernel.y`; needs `qemu-system-x86_64`) |
| os | `test/os/`: Y-OS (`make os`) built by both compilers (identical images), then scripted shell sessions booted under qemu and compared with their transcripts (`src/tools/ytest/yos.y`, `ytest os-session`); a session with a sibling `NAME.wav` also asserts the recorded audio is not silent. The kernel modules are `os/kernel/*.y` (yunix: directories, pipes, threads, tty, AC97, AF_UNIX;) |
| treeshake, std-suites | the unused-code cost ratchets, plus four checks a runtime addition must pass: a program that allocates nothing names no `y_alloc` and no collector block, `--gc=auto` omits the collector for a one-shot allocation while `always` keeps and `never` drops it (same output), `ytest deadcode` counts instructions the shake leaves unreachable (`test/treeshake/deadcode.txt`), and `test/treeshake/shapes.txt` records the size of the shapes a runtime change moves first; the `test/std/` self-test suites |

## Reference data

Generators are not part of a normal test run. Use `./ycc run FILE -- OUT`
with a temporary path before replacing a tracked `fixtures.bin`. Omit the
argument to write the default path. Codec versions can affect the encoded
bytes; check the corresponding fixture before accepting changes.

| File | Reference |
|---|---|
| `test/data/audio/make.y` | WAV and FLAC, using `flac` and independently computed PCM |
| `test/data/img/make.y` | ImageMagick 7 (`magick` and `identify`) |
| `test/data/zlib/make.y` | Linux x86-64 system `libz.so.1`, not `std.zlib` |

`./ycc run test/data/algo/ref.y` prints the expected output for `t411_algo`.
`./ycc run test/data/zlib/ref.y -- FILE` prints the decoder portion of
`t412_zlib` for a fixture file, defaulting to the checked-in one.

## Ownership fuzzing

`ytest fuzz --own [ITER] [SEED]` checks the pass that frees strings
(`src/y/own.y`, `src/tools/ytest/fzown.y`). It writes random programs over
strings and arrays of strings, works out with its own interpreter what each
must print, and runs three builds: `--gc=always` (is the program itself right),
`--gc=poison` (was something freed too early) and the default (is memory reused
correctly). It then compares the blocks still allocated after 100 and 2100
rounds, which finds leaks. Findings are reduced and saved under `_check/fuzz`.
`FUZZ_SHOW=1` prints the program of one seed, `FUZZ_WHY=1` says why programs
were refused. Run 2,000 programs (about 40 seconds) after changing `own.y`,
`arch/own.s`, `escape.y` or `lifetime.y`.

## Data fuzzing

`ytest fuzz --data [ITER] [SEED]` mutates seed inputs (`test/data/*/fixtures.bin`
and the encoders' output) of the std decoders that parse outside bytes
(`audio`, `img`, `zlib`, `json`, `regex`, `utf8`; `test/fuzz/data.y`) by
truncation, bit flips, random bytes and length fields set to 0, 1, 0x7fffffff
and 0xffffffff, and saves any trap, timeout or cap hit with its input under
`_check/fuzz`. Turn each finding into a hostile-input case in the decoder's
`t*` fixture. A short run (500 inputs per decoder) is in `std-suites`.
