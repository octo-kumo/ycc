# Bootstrapping and Verifying ycc

The compiler is written in Y. How can a machine that has no Y compiler build the first one? The repository keeps a generated C snapshot. It is a starting point for compiling the Y sources, not the backend used for ordinary Y programs.

## Distinguish the artifacts

- `src/y/ycc.y` is the driver of the maintained Y compiler. Its imports bring in the other passes.
- `bootstrap/ycc.c` is generated GNU99 C. `bootstrap/sources.json` records source hashes for the checkpoint.
- `cycc` is the executable built from that seed, using `src/c` and bootstrap runtime support.
- `ycc` is a verified, packed native compiler. `ynew` is the development compiler built through successive generations.
- `refs/ycc.ref` is a separately blessed comparison binary. It is **not** scratch space and may intentionally be older than the working sources.

Do not edit either generated bootstrap file by hand. A change to the ordinary language belongs in the Y implementation. A missing translation needed for self-hosting may also require a change to the generator.

## Build from the seed

In a checkout on Linux with the prerequisites in `PORTING.md`:

```sh
make cycc
make ycc
./ycc --version
```

GCC builds the seed and links the Boehm collector. The normal recipe uses `-O1`. Unoptimized C keeps many boxed temporaries in each frame and can exhaust the stack sooner on deeply nested input. A plain `cycc` reads support sources from disk. It is not the standalone artifact to distribute.

The seed compiles the current Y compiler. The recipe builds launcher stubs, attaches a standard-library pack, and asks the resulting compiler to compile those same Y sources. It compares the **compiler bodies** byte for byte. The attached data is deliberately outside that particular comparison.

## Understand a fixed point

Call the compiler you start with B. Let S be one fixed source tree and hold the options constant. Each arrow means “use the compiler on the left to build S.”

```text
B  ->  generation 1  ->  generation 2  ->  generation 3
```

`make ynew` compares generations 2 and 3. An old compiler may have built a first generation with different code generation. Once that first generation implements the new rules, successive builds should stabilize. `BOOT` selects a starting compiler that understands the required syntax.

Passing the comparison establishes reproducibility for this input. It does not prove semantic correctness. A compiler that consistently implements an operator incorrectly can still reproduce itself. That is why a checkpoint also needs independent examples and corpus comparisons.

## See how the C is produced

`tools/bootstrap-c.py` asks a working Y compiler for the checked representation of the compiler sources. `tools/bootstrap/yast.py` and `tools/bootstrap/cgen.py` support the translation. This route reuses Y resolution, parsing, renaming and checking. The generator is not a second independent parser for the whole language.

A local not shared by a closure can become a C local. Shared captures need lexical environment storage. Small integers use tagged immediate values; larger ones and closure pointers use boxed data. The runtime in `src/c/yv.c` and `tools/bootstrap/runtime.h` supplies value operations that do not map to one C operation. Byte buffers use packed bytes. These choices let the seed implement the subset used by the compiler without promising full native Y behavior for every possible application.

A change to that translation should be checked with `make c-bootstrap-test`. `make c-bootstrap-smoke` also checks that the generated compiler can build a small program. These tests answer a different question from “can the current compiler rebuild itself?”

## Inspect what travels with ycc

A packed compiler has a native body followed by frames. Read the layout from left to right:

```text
compiler | launchers | length | YCCSTUB1 | std pack | length | YCCPACK1
```

The final eight-digit length and marker allow the compiler to locate the library pack from the end. The preceding frame supplies the launchers used when producing self-decompressing Linux programs. This is distinct from applying `--pack` to an application.

`unit_io.y` serializes compiled interfaces, bodies, summaries and tokenized generic templates. The four generic companions for collections, sorting, synchronization and CPU parallelism let the importing program specialize templates. The pack also includes architecture blocks and web assets. Entries are compressed separately so a compile need not expand every module.

A packed compiler cannot see a library edit by magic. Compare `./ycc run app.y` with `./ycc run --std=source app.y` when developing a library inside the checkout. Rebuild the compiler to refresh the pack. An independently copied executable normally has no source tree available for the second command.

## Understand package caching

A project object is not a blessed compiler or a standard pack. It caches the compilation of a package. The key includes source and settings, dependency interfaces, consumed standard interfaces and relevant generic templates. Stored diagnostics can be replayed on a hit. A checksum or format mismatch should rebuild the object rather than causing stale facts to enter a different compilation.

`ycc build --build-plan` is the first place to look when a project seems to rebuild too much or too little. Change only a warning level, then only a dependency interface. Observe the decisions separately.

## Test a compiler change

Start with one small fixture. A positive fixture pairs a `tNNN_name.y` file with its `.expected` output. A negative fixture starts with `e` and carries an expected diagnostic. Tests that write files declare a scratch directory and use relative paths.

```sh
make fixture MATCH=json
make dev SUITES="native ycc"
```

These commands test current sources; they do not establish C-seed parity. After a front-end or emitter change, run the matching compiler fuzz checks described in `AGENTS.md`. Use the ownership and web fuzzers for changes to their respective passes. For assembler changes, `make asm-check` checks the assembly with GNU as. Check performance with the project benchmarks rather than inferring it from instruction count alone.

## Refresh a checkpoint deliberately

The next operation **writes the tracked seed and manifest**. It is for compiler maintainers, not a prerequisite for running a Y program. Review the working tree first.

```sh
timeout -k 5s 1200s make bootstrap-update </dev/null
```

The target generates C from the current Y compiler, builds that C with the collector, runs successive Y generations and compares the result to the independently built native compiler. Only after the comparisons succeed does it refresh the seed, update the source manifest and install the verified `cycc`. A timeout is not a successful checkpoint. On a slower machine use a longer bounded budget and recheck the final comparisons.

## Review differences before replacing a reference

```sh
make corpus-diff FILES="test/y/native/t494_map_snapshot.y"
```

Classify the difference. Different bytes with identical output may be an intentional optimization. Different diagnostic wording may be expected for a negative test. A formerly accepted program that now fails needs an explanation. A changed output must be compared against the intended behavior, not merely accepted because a new compiler produced it.

At an approved checkpoint, `make rebless-full` compiles a standard pack with C, checks seed self-compilation, compares C and native packs, and runs Linux and Windows-target port comparisons. Only a successful gate installs the packed reference, updates `refs/SHA256SUMS` and copies the compiler into place. The shorter `make rebless` is a development path, not the same audit. Neither is a substitute for running Windows runtime tests on Windows.

Do not replace a reference to make a difference disappear. Keep the old baseline until the changes are understood. For an independent clean build of committed sources, `make clean-bootstrap-check` exports **HEAD**, not uncommitted edits.

Before pushing, use `make release-check` to test the pending tree, including new non-ignored sources. It compares the regenerated seed and manifest, exercises the CI suites and builds the release packages and website without publishing them. `make release-check RELEASE_FULL=1` also runs the full port comparison in the temporary checkout, leaving the local reference intact. See `PORTING.md` for prerequisites.
