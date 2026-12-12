# AGENTS.md — y compiler

The contributor guide: how to build and test the tree and the rules a change
follows, for people and coding agents alike. Reference material lives beside
it: `docs/compiler/README.md` (how ycc works, pass by pass, and where to make a
change), `docs/compiler/modes.md` (the std pack, `--gc` and regions, `--ob`,
`--pack`), `docs/TARGETS.md` (targets and the Windows runtime),
`test/SUITES.md` (what each suite pins), `PORTING.md` (the C seed) and
`src/tools/lsp/LSP.md` (the language server).

`src/y/` is the compiler, with its own x86-64 assembler and ELF/PE writers.
`bootstrap/ycc.c` is a generated GNU99 seed; `src/c/` contains only its value
and host runtime. Maintain compiler passes in Y and refresh the seed with
`make bootstrap-update` after the self-compilation gates pass.

## Build

- `make help` lists every target. `make` → `./cycc` (the generated C seed);
  `make ycc` → `./ycc` with the std pack attached, verified to self-compile to
  the same bytes; `make yserve` → the language server (`cycc` and `ynew` must
  produce it byte-identically); `make ytest` → `./ytest`, built by native `ynew`
  (falls back to `cycc` when `BOOT` is absent): every suite, gate and
  measurement tool, in Y (`./ytest help`). No shell drivers remain besides
  `test/sh/capped.sh`.
- **Under 4 GB of memory, always** — a runaway compile must fail with "out of
  memory", not take the machine down. The Makefile runs recipes through
  `test/sh/capped.sh` (`ulimit -S -v 3670016`); by hand,
  `(ulimit -v 3670016; timeout … cmd)`, valgrind/gdb/perf included. Hitting the
  cap is a bug to fix, never a reason to raise it. ASan has its own cap
  (`make asan`, `make test-asan`, `ASAN_OPTIONS=hard_rss_limit_mb=3500`);
  programs a sanitized compiler emits still run under the normal one.
- Scripts and recipes make their scratch space with `mktemp -t` (so `$TMPDIR` is
  honoured) and clean it up; never a fixed `/tmp` name. A `test/y/native`
  fixture that writes files starts with `// scratch` and uses relative paths:
  the harness runs it in a scratch directory.
- Never commit artifacts: `*.o`, `cycc`, `cycc.exe`, `cycc-asan`, `ycc`, `_ycc*`,
  `ynew`, `ytest*`, `*.pack`, `a.out`, `_check/`, `_ktmp/`. `refs/` is gitignored
  and is **not** disposable: it holds the blessed reference compiler
  (`refs/ycc.ref`) every comparison is made against. A fresh checkout has none;
  the first `make ynew`/`make test` seeds it from `./ycc`, and `make rebless`
  replaces it.
- **No std source or runtime assembly is embedded in the compiler.**
  `src/y/std/*.y` and `src/y/arch/*.s` are compiled into the std pack attached
  to `ycc`; edit them directly (there is no generator, and `str.y` holds no
  string literals). A packed `ycc` does **not** see an edit to either until it is
  rebuilt (`STD_SRCS`, `ARCH_SRCS`); test one with `cycc`, `--std=source`, or
  `make ynew`. A project-local `name.y` (beside the importer or in a package
  root) shadows the std unit `name`. Whole-line `#` comments in `arch/*.s` are
  dropped before the in-tree assembler sees them; `make asm-check` checks the
  files with GNU `as`.
- **Windows is tested on a real Windows machine, never under wine** (wine is more
  lenient than the kernel about alignment, import tables and syscall numbers, so
  a program can pass under it and not start on Windows). The PE runs are
  therefore not in `make test`: `make pe-test` (`ytest pe-gate pe-packinv
  pe-fixtures`) and `make pe-cycc` (`ytest cycc-win`) send them to the machine
  named in the git-ignored `.pe-vm.conf` (`pe-vm.conf.example`; ssh plus a
  directory both sides see, or `backend = local` on a Windows host, where `make`
  picks that by itself). Run them after touching `pe.y`, `arch/w*.s`, `os_call`
  names or a std unit's Windows path; they are not run on every change, so a PE
  regression can sit unseen until then. `make cycc.exe` cross-builds the seed
  for Windows with mingw; `pe-gate` and `pe-port` need no Windows machine.
  - **Every std module runs on the Windows target**: `pe-fixtures` ends with no
    PE-only failure. Where the platforms rightly differ a fixture says so in a
    file beside it: `NAME.skip.win` (the text is why: something Windows does not
    have, e.g. the raw Linux `syscall`, symlinkat, a POSIX shell, or takes an
    hour there) or `NAME.expected.win` (what the PE prints instead).
    `test/pe/NAME.args` / `.env` give a program its raw command line and
    environment.
  - Nothing in a std unit reaches the kernel except through `os_call("y_os_…")`;
    the Windows half of every name is in `src/y/arch/w*.s`. Before touching them
    read [docs/TARGETS.md](docs/TARGETS.md#windows---targetwin): a real kernel
    requires 8-byte aligned pointer arguments to Nt calls, a 16-byte aligned
    stack at DLL calls and a non-zero IAT start, and a window's DC is not
    readable from an ssh logon.

## Changing the compiler

1. Change `src/y`, add fixtures and docs. Use native `make ynew ytest` for
   development; refresh the generated C seed after verification, at a bootstrap
   checkpoint rather than after every edit. `make fmt` formats `src/y`,
   `src/y/std` and `src/tools/lsp` **in place** with the editor's formatter
   (`src/tools/lsp/fmt.y`, LSP.md R3); `make fmt-check` is the gate —
   **idempotence** over the tree (0 non-idempotent) plus a `src/y` fixed-point
   count that is a signal, not a gate (files that differ follow the formatter's
   deliberate author-layout policy, LSP.md R3.6, so run `make fmt` only when the
   reformatting is wanted). A buffer the scanner cannot lex is skipped, never
   mangled. `src/c` is not formatted: it is a Y formatter.
2. Daily feedback: `timeout -k 5s 60s make ynew ytest </dev/null`, then run the
   relevant suites with the native compiler, for example
   `CYCC=$PWD/ynew YREF=$PWD/ynew YCC=$PWD/ynew timeout -k 5s 60s ./ytest -j4 native ycc </dev/null`.
   This checks fixture expectations; it does **not** check C/Y parity. Keep the
   old reference until any intended behavior/code differences have been
   reviewed (`make corpus-diff FILES="..."`, `make bench`). `make check` is the
   explicit, slower complete measurement — builds `./ynew` from `src/y` with the
   blessed compiler (generations 2 and 3 byte-identical), requires `cycc` to
   build it byte for byte, runs the fast suites with it as the reference, then
   compares with `BASE` (`refs/ycc.ref`): programs that compile or behave
   differently, benchmark instruction counts, and the SCORE. **Read every
   difference it lists.** Run the relevant slow suites explicitly, or
   `make test-all` for all 31.
3. `make rebless` — native development bless (about 9 s on 8 cores with `-B`):
   builds `ynew` from `BOOT`, checks generations 2 and 3 are identical, runs the
   `native` and `ycc` suites with native Y, then installs `refs/ycc.ref`
   (+ `./ycc`, `refs/SHA256SUMS`). The **whole target, including prerequisites,
   has a 60 s timeout** (`REBLESS_TIMEOUT`); a failed build or suite never
   installs a reference. No C seed build or C corpus sweep runs here.
4. At a bootstrap/release checkpoint, run
   `timeout -k 5s 120s make bootstrap-update </dev/null` and
   `make rebless-full` (about 70 s, 120 s limit `REBLESS_FULL_TIMEOUT`): the
   C-seed self-compile/fixpoint and exhaustive Linux/PE C/Y port gates before
   installation. Required after changing the C generator/runtime or refreshing
   the seed; not the per-edit loop. Commit with the relevant verification
   numbers.

Standalone: `make ynew`, `make port-check` (failures only), `make corpus-diff`
(`FILES="a.y b.y"` narrows it), `make bench`, `make bench-ir`. `make check`,
`make port-check` and `make test-all` can take many minutes.
**Do not start these unbounded during development.** Give every command a
timeout and stdin from `/dev/null`; use 60 s for the native loop. A timeout is a
failure to investigate, not a reason to rerun with an unbounded wait. Run a
slow audit deliberately with an explicit larger budget when its coverage is
needed.

**Performance.** Anything that can move compile time, output size or program
speed gets `make check`'s numbers plus `make bench` in the commit message. A
SCORE within 100 ± 2.5 is no change; instruction counts are exact. Explain what
moved with the callgrind table, `perf`, or `ycc --time`.

## Run / verify

- `./ycc f.y -o /tmp/b && /tmp/b`; the same through `./cycc`; `./ycc --emit=asm f.y`;
  `ycc run f.y` compiles and runs; `ycc --emit=source f.y` dumps the source the
  pass saw (meta blocks expanded); `ycc build` / `ycc vendor` for `y.toml`
  projects. Always feed `</dev/null` in scripts.
- `--gc=never|auto|always|stress` (default `never`): checked lifetimes, with no
  collector unless explicitly enabled; unproved reclamation is an error. Native
  compiler build recipes use `--gc=never`; tool recipes and the legacy test
  corpus use `--gc=auto`. `--gc=stress` runs a cycle at every allocating slow
  path (the `gc` suite; a very slow build). `region { .. }`, `heap { .. }` and
  the heap report (`-W 1`): [docs/compiler/modes.md](docs/compiler/modes.md).
- `--ob` (obfuscation, ELF and PE; `ytest obf` is the slow suite, t900–t913 in
  `test/y/native` the daily smoke test, `make obf-audit` the external checks)
  and `--pack[=METHOD]` (a self-decompressing binary, Linux ELF only;
  `make pack-bench`): [docs/compiler/modes.md](docs/compiler/modes.md).
- `./ycc --time f.y` prints a phase table to stderr. Builtins: `clock_us()`,
  `heap_used()`, `eputs(v)`.
- `-g` adds symbols, DWARF and section headers (code unchanged), so `perf`,
  `valgrind --tool=callgrind`, `gdb` (`break file.y:N`, no variables), `nm` and
  `addr2line` name things.
- A built `ycc` is self-contained: every std unit travels precompiled in its std
  pack, so a copy in an empty directory compiles programs with no source
  anywhere.

## Tests

`make test` runs the 15 fast suites, `make test-slow` the 16 slow suites, and
`make test-all` all 31 (`./ytest -j4 all`; `./ytest -j4 port native` for a
subset). They take `CYCC`, `YREF`, `YCC`, `YSELF`, `YQUIET` and `YPORT_SELF` from
the environment. What each suite pins: [test/SUITES.md](test/SUITES.md); the
ones to know are `port` (every `test/y/**.y` compiles to identical bytes under
`cycc` and the reference), `native` (`test/y/native/t*` output and `e*`
rejections), `fixpoint` (three self-compiles byte-identical, `src/y` and
`src/y/std` warning-free), `coverage` (every diagnostic and manual section has
a checked test, `test/COVERAGE.md`) and the ratchets in `test/pack/sizes.txt`
and `test/treeshake/`.

Run by hand (not in `make test`): the Windows gates above (`make pe-test`,
`make pe-cycc`), `ytest w-sysno`, `ytest run-parity` (`ycc run` == compile +
execute), `ytest mem`, `ytest gcov`, `make lsp-e2e`, the math sweeps
(`ytest math-exact`, `math-float`, `math-edges`), `ytest oom`,
`ytest install-vscode`, and `make web-browser` (headless Chromium/Firefox; needs
a browser, not part of `all`).

Fuzzing (`ytest fuzz [ITER] [SEED]`): mutates corpus programs and compiles each
with both compilers under the cap and a timeout; a crash or a divergence is
saved with its input. Run it after touching the lexer, parser, checker or
emitter, and turn each finding into a `test/y/native/e*.y` fixture. Malformed
input gets an error at the offending token — never a crash, never silent
acceptance. `ytest fuzz --data` does the same for the std decoders that parse
outside bytes ([test/SUITES.md](test/SUITES.md#data-fuzzing)); turn each finding
into a hostile-input case in the decoder's `t*` fixture.

## Pipeline

The passes, in order, are in
[docs/compiler/README.md](docs/compiler/README.md#the-whole-pipeline). Lint
warns about the program's unit and its packages, never a std unit. `y_` is a
**reserved prefix**: such a def is emitted under its bare name because generated
code calls it by label, and a program's own `y_` def replaces the std one at
link time.

## Y code style (hard rules)

- An **empty block is legal** and void — `{ }`, no `0;` filler. A block's value
  is its last statement **without** a `;`: `{ f() }` is `f`'s value, `{ f(); }` is
  void. `if` arms need not agree: disagreeing arms make the `if` void.
- Postfix binds tighter than unary: `!x.y` is `!(x.y)`, `x.y[i]` is `(x.y)[i]`.
  `&&`/`||` short-circuit and take any non-zero value as true.
- Recursion is `self`, never the function's own name.
- `#{ … }#` is a **meta block**: compiled and *run* at compile time, its output
  spliced in its place. Top level only; the generator runs in a forked child, so
  a trap in a block is a diagnostic rather than a dead compiler. In a file with a
  block, a top-level statement must be a declaration.
- `ndef f(params) -> T [= "label"];` declares a bodyless def implemented by an
  assembly label (`y_` prefix, top level, return type written).
- A nested `def` captures the bindings already in scope where it is written;
  captures are shared with the enclosing scope. The generated bootstrap supports
  closures. Top-level variables are globals, never captures. Lexical value
  bindings shadow imports.
- Arrays, maps and records are **references**; strings and numbers are immutable
  (`s += t` may append in place only into a buffer nothing else can see).
- Arrays are **homogeneous**. Records are **exact**: a record type is its fields,
  and a record goes only where its own type — or a union holding it — is expected.
- **No unknown types**: every parameter is annotated or has a literal default;
  `[]`/`none` take their type from the annotation or the context; a forward-called
  def has its return type written. A union field other than the shared ones is
  read after a cast (`let c: Call = node;`, or a `match` binding); a cast copies
  when the layouts differ, so never write through one expecting the union to
  change.
- **No warnings** in `src/y` or `src/y/std` (`src/tools/ytest/su_fixpoint.y`). An unused
  parameter is fine, an unused local is not. A record or union type used in more
  than one place gets a `type` alias in the module that owns it.
- `/** … */` is a **doc comment**: the scanner marks it and the server shows the
  comment above a declaration in hover. Keep it short, and keep `//` shorter.

## Arrays and pointers

- `a + b` → a NEW array (the operands untouched). `arr + elem` / `elem + arr` → a
  new array with one element. `arr += v` → in place: an array of `arr`'s element
  type appends wholesale, anything else pushes one element. `arr *= v` → prepends
  one element, in place. `a = b` → both names alias one array.
- `arr.length` (also `str.length`) is `len(arr)`; `arr.ptr` is a `*T` to the first
  element (arrays only — string bytes may live in `.rodata`).
- `s.m(args)` on a `str` is a string method: one table, `str_method` in `types.y`,
  feeds the checker and the emitter. Method names are not reserved words.
- `const x = v` fixes the value as well as the binding: every store through a
  place, `op=`, `++`/`--` and in-place `+=`/`*=` on a const array are type errors.
  A pointer still launders it (`&a[0]`, `*p = 1`) — the checker does not follow.
- A **fixed** `[T; N]` cannot grow: `+=`/`*=` on it is a type error.
- `x++`, `++x`, `x--`, `--x` and `x op= e` evaluate the target's subexpressions
  exactly once.
- `& | ^ ~ << >> >>>` take integers and bind tighter than comparisons
  (`x & 1 == 0` is `(x & 1) == 0`). `>>` is arithmetic, `>>>` logical; a count of
  64 or more shifts every bit out, a negative count traps.
- **Sized integers and packed records** (`K.tint`, `K.tpack`): `i8 i16 u16 i32 u32 u64` and the
  `be`/`le` forms are types only behind a pointer (`*u32`) or inside `packed { .. }`; `*p` is a long,
  a store truncates. `packed { f: T, .. }` (fields in order, no padding) and `bits u8 { a, b, n: 3 }`
  (one bit per bare name, from the low end) describe raw memory: a value is the ADDRESS of its bytes,
  `h.f` is a typed load/store at a constant offset (`gen_pack_load`/`gen_pack_store` over
  `gen_ptr_load`/`gen_ptr_store`), `sizeof(T)`/`offsetof(T, f)` are constants. rename inlines aliases,
  so a packed type is structural; no str/array/map/record field (the collector does not read raw memory).
- Pointers: `&x`, `*p`, `p + n` / `n + p`, and `p - q` for identical pointer
  types. Only `+=`/`-=` take offsets (`*p *= n` is an error), and `*long + *long`
  is not an expression.

## Layout

`docs/compiler/README.md` ("Reading order", "Where to make a change") maps the
compiler's modules. Not obvious from the names:

- `src/y/native.y` is the backend (the section map is at the top) and holds the
  meta pass; `src/y/.ycontext` makes editor analysis of compiler modules use
  `ycc.y` as the entry point, with the open document's unsaved text overlaid.
- `src/tools/lsp/` is `yserve` (`LSP.md` is the design; the VS Code extension is
  under `vscode-y-lang/`, `make lsp-ext` / `lsp-vsix`). Syntax highlighting is
  the extension's **TextMate grammar**; the server does diagnostics, hover,
  definition, completion and formatting. `ytest check-names` checks for
  declarations that collide after source splicing.
- `os/` is Y-OS (`os/kernel`, `os/uland`, `mkfs`, `os/manifest.txt`; the
  manual's "Y-OS and yunix" chapter); `examples/` ship in its `/bin`.
- `src/web/` is the JavaScript host for `--target=web` (the manual's web chapter
  and `docs/TARGETS.md`). `bench/` holds benchmarks and the compare/profile
  scripts; `docs/` the manual (`make docs`).

## Native backend

Unboxed 8-byte values (`long`/`int`/`byte`/`bool`/`float`/`ptr`/`str`/option/
function); `[byte]` arrays are packed. Stable heap headers `{len, cap, data,
front}` with capacity doubling at the back for `+=` and room reserved in front for
`*=`, so both are amortized O(1); `s += t` on an owned `str` likewise. Closures
are `[code, caps…]` records; records are laid out by field name (a union member:
the shared fields first) with a pointer to their type descriptor before the
fields. `for`/`for..in`/`foreach`/`while` with `break`/`continue` (a jump out of a
`def` nested in a loop is refused by the checker); block expressions; `type`
aliases, record unions and `match`. Threads (`spawn`/`join`, `mutex`/`lock`,
`sem`) are `clone(2)`s with a heap of their own; processes are `fork`/`wait_pid`;
every exit is `exit_group`. `ycc` is native-only — no cc/as/ld at run time — and
the shipped binary is a static ELF carrying its std pack.
