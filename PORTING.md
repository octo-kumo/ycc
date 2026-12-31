# Bootstrap

The compiler is written in Y (`src/y/`). To build it from nothing but a C
compiler, the repository carries `bootstrap/ycc.c`: GNU99 C **generated** from
the Y sources, not a handwritten port and not an embedded binary. Never edit it
by hand; regenerate it with `make bootstrap-update`.

| path | contents |
|---|---|
| `bootstrap/ycc.c` | the generated compiler (the "C seed") |
| `bootstrap/sources.json` | the Y modules the snapshot was generated from |
| `src/c/` | the seed's boxed value runtime (`yv.c`, `yv.h`, `ylong.h`) and host shim (`host.c`, `host.h`) |
| `tools/bootstrap/` | Y generator and regression fixtures, closures and syscall buffers (`runtime.h`), collector glue (`gc.h`) |

## Before pushing

After a compiler or generator change, run `make bootstrap-update` and include
both generated files in the commit. If a language change requires an
intermediate compiler, pass it as `BOOT=/absolute/path/to/compiler` for that
update. The tracked seed must then work without that compiler or any download.

Run `make release-check` on Linux x86-64 with GCC, libgc, GNU make, Git,
tar, unzip, Node 22 and npm. The extension build needs the npm registry or
a populated cache. Set `NODE` to the absolute Node 22 executable if necessary.
The gate exports the pending working tree (including
new non-ignored files, excluding local binaries and caches) to a temporary
directory. CI sets `RELEASE_REF` to export the exact commit instead. The gate
compares the packed compilers, regenerates and compares the seed and manifest,
runs the generator fixtures, fast suites, CLI, package and semantic checks,
verifies the grammar and generated compiler docs, builds the Handbook and checks
all release artifacts, including the installed contents of the VSIX.
Use `RELEASE_FULL=1` to add the full Linux/PE port audit in this disposable
directory. Neither mode changes `refs/`, stages files or publishes anything.

The version is the next patch tag in the `VERSION` major/minor line, based
on available tags. CI fetches all tags. `RELEASE_OUT=/absolute/new/directory`
retains `tag`, `dist/` and `site/` for inspection. On a successful push to
`master` GitHub publishes those tested assets without rebuilding. Only change
`VERSION` to start a new major/minor line.

## Targets

- `make clean-bootstrap-check` exports HEAD with `git archive`, builds `cycc`,
  `ycc` and `ynew` offline and compares the packed executables. It needs Git,
  tar, GNU make, GCC and libgc.so.1. It leaves `refs/` alone.

- `make cycc` — GCC builds the seed. Needs `libgc.so.1` (Boehm GC); no Y
  executable is required. Build it at `-O1`: at `-O0` GCC keeps enough boxed
  temporaries per frame that deeply nested input can overflow the host stack
  before Y's own nesting guard runs. The seed raises its soft stack limit to
  16 MiB if needed, up to the host hard limit.
- `make ycc` — the seed builds the root `y.toml` project without caches.
  Make attaches the pack stub and std pack to `build/ycc` to produce `./ycc`,
  then compares a standalone self-compile with `build/ycc` byte for byte.
  For a local unpacked build, run `./ynew build`. `./ynew check` checks
  the project, and `./ynew test` runs the compiler units in `src/y/test/`.
- `make ynew` — a compiler supporting the current syntax (`BOOT`, default `./cycc`) builds
  `src/y`, then the result builds itself twice; generations 2 and 3 must match.
  Self-hosted generations use checked `--gc=never`: a process arena owns
  compiler state until exit, with inner scratch regions.
- `make bootstrap-update` — generate C from current Y, compile it with the
  collector, verify three Y generations, compare them with the independent
  native build, then refresh `bootstrap/ycc.c` and `bootstrap/sources.json` and
  install the verified executable as `cycc`. Allow time for the C build:
  `timeout -k 5s 1200s make bootstrap-update </dev/null`.
- `make bootstrap-check` — compare a regenerated seed and its source manifest
  with the tracked pair without changing either.
- `make rebless` / `make rebless-full` — install a new reference compiler; the
  first is the native development path (60 s budget), the second adds the
  C-seed self-compile and the exhaustive Linux/PE C/Y port gates (120 s budget).
  The full bless compiles the std pack once with C, compares it byte for byte
  with the native pack, and reuses it for every corpus check.
- `make c-bootstrap`, `c-bootstrap-gc`, `c-bootstrap-test`,
  `c-bootstrap-smoke` — the generator on its own: emit `_check/bootstrap.c`,
  build it (without or with the collector), compare the generator's fixtures
  with native Y, and compile Hello World with the generated compiler.
- `make cycc.exe` — cross-build the seed for Windows with mingw (no collector,
  no meta execution; a 16 MiB stack to cover the same nesting depth as Linux).
- `make asan` / `make test-asan` — the seed under ASan+UBSan, without the
  collector; use bounded fixtures.

## How the generator works

`make bootstrap-update` first builds `ynew` from the checked-in seed. The
generator runs as a Y program; it does not require a published `ycc`. For a
single translation, after `make ynew`:

```sh
./ynew run tools/bootstrap/generate.y -- src/y/ycc.y -o /tmp/ycc.c
```

`frontend.y` imports the compiler's resolver, parser, renamer and checker.
It hands the checked tree directly to `cgen.y`, retaining each linked unit's
own type information. `bindings.y` finds captures; `operations.y` and
`intrinsics.y` lower operations and builtins. `modules.y` lists the linked
standard library definitions. `update.y` hashes the inputs and compares or
installs the generated files. Add focused translation cases under
`tools/bootstrap/fixtures/` and run `make c-bootstrap-test`.
Globals and uncaptured locals become C variables; only shared captures use
reference-counted lexical environments. The GC build tags small integers and
keeps closure pointers in traced boxes. Without GC, a 64-bit host uses the
full signed 63-bit immediate range to avoid retaining temporary boxes. Typed integer
operations bypass dynamic dispatch, other operators use numeric opcodes, record
literals share constant key arrays, and field accesses cache an index that is
validated against the record. `[byte]` buffers are packed, raw string and byte
allocations use Boehm's atomic allocator, and `y_copy_fwd` keeps overlapping
forward-copy semantics, so the seed decodes the same std pack as native Y.

The package driver uses the Y standard library's SHA-256 and hex routines.
The generator includes their referenced definitions in the C seed so both
compiler builds compute the same lockfile tree digest.

A plain `cycc` has no std pack attached and reads `src/y/std` and
`src/y/arch` from disk, so it sees edits to them immediately.

Limits: no tail-call elimination, incomplete pointer operations, and not every
std API. Unsupported AST forms fail generation; unsupported dynamic calls fail
at run time.

## Compiler metadata

Several compiler tables are Y data expanded by meta blocks before ordinary
type checking, so the seed and the native compiler share one definition:

- `builtin_schema.y` — checker signatures, intrinsic result rules, native dispatch.
- `type_codec.y`, `unit_codec.y`, `ir_schema.y` — paired pack encoders and
  decoders generated from wire codes and field order.
- `dispatch_codegen.y` — typed AST dispatch for the checker, linter and emitter.
- `emit_recipes.y` — fixed instruction sequences as emitter helpers.
- `array_lower.y` (with `quote_codegen.y`) — array methods lowered to ordinary
  Y syntax trees, so a new architecture implements only ordinary operations.
- `type_rules.y` — container comparisons from field rules.
- `language_schema.y` — string-method signatures and the shared word
  vocabulary used by the checker, the language server and the TextMate grammar.

Refresh the seed after editing any of these schemas.

## AArch64

`make ycc-aarch64` builds a Linux AArch64 compiler that defaults to AArch64
output and accepts `--target=linux` for x86-64. Host syscalls live in
`src/y/host_linux.y`, selected by the running executable's machine, so meta
blocks always run on the host. `ytest aarch64` checks cross-host output,
source-free packed operation and two byte-identical self-compiles under
qemu-user. See `docs/TARGETS.md` for the ABI.
