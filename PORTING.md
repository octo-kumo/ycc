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
| `tools/bootstrap/` | the generator (`cgen.py`, `yast.py`), closures and syscall buffers (`runtime.h`), the collector glue (`gc.h`) and its fixtures |

## Building across the Result migration

The tracked seed predates `fail` and `Result<void, E>`. Until the next
bootstrap checkpoint, build an intermediate compiler in a full checkout:

```sh
mkdir -p _check
tools/bootstrap-result.sh refs/ycc.ref _check/transition
make BOOT=./_check/transition dev SUITES="native ycc"
```

The script combines the current compiler with the standard library and
three I/O clients from `2374fda` in a temporary tree. The intermediate
compiler reads the new library from disk. You can also start with
`make cycc` and pass `./cycc` instead of `refs/ycc.ref`. Neither the seed nor
the reference is replaced. Keep passing `BOOT=./_check/transition` when
rebuilding. Generation parity checks the self-hosted compiler, not the C
seed. Regenerate the seed separately at the next checkpoint.

## Building across the print change

A compiler from immediately before the output rename needs an intermediate
parser to read the new calls and newline separators. In a full checkout,
run the following with a packed compiler from that revision. The script
builds in a temporary directory using the previous sources from Git.
This older transition is not needed for the Result migration.

```sh
mkdir -p _check bootstrap
tools/bootstrap-print.sh /path/to/previous/ycc _check/transition
make bootstrap-update BOOT="$PWD/_check/transition"
make ycc
```

## Targets

- `make clean-bootstrap-check` exports HEAD with `git archive`, builds `cycc`,
  `ycc` and `ynew` offline and compares the packed executables. It needs Git,
  tar, GNU make, GCC and libgc.so.1. It leaves `refs/` alone.

- `make cycc` — GCC builds the seed. Needs `libgc.so.1` (Boehm GC); no Y
  executable is required. Build it at `-O1`: at `-O0` GCC keeps enough boxed
  temporaries per frame that deeply nested input can overflow the host stack
  before Y's own nesting guard runs. The seed raises its soft stack limit to
  16 MiB if needed, up to the host hard limit.
- `make ycc` — the seed compiles current Y, attaches the pack stub and the std
  pack, and checks that the result reproduces itself byte for byte.
- `make ynew` — a compiler supporting the current syntax (`BOOT`, default `./cycc`) builds
  `src/y`, then the result builds itself twice; generations 2 and 3 must match.
  Self-hosted generations use checked `--gc=never`: a process arena owns
  compiler state until exit, with inner scratch regions.
- `make bootstrap-update` — generate C from current Y, compile it with the
  collector, verify three Y generations, compare them with the independent
  native build, then refresh `bootstrap/ycc.c` and `bootstrap/sources.json` and
  install the verified executable as `cycc`. Give it a deadline:
  `timeout -k 5s 120s make bootstrap-update </dev/null`.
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

`tools/bootstrap-c.py` exports a typed AST using the Y compiler's own resolver,
parser, renamer and checker, and `tools/bootstrap/cgen.py` emits C from it.
Globals and uncaptured locals become C variables; only shared captures use
reference-counted lexical environments. Small integers are tagged immediates;
large integers and closure pointers stay boxed and traced. Typed integer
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
