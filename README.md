# ycc — the Y compiler

> ycc might mean 'y code compiler' or 'yun's crappy compiler' or 'y compiler collections'
> The original version is over here: https://github.com/octo-kumo/compiler , it has a VM that interprets Y 
> This version was made with heavy use of AI Agents!!

A self-hosting compiler for **Y**, a small, statically checked systems
language. By default `ycc` compiles a Y program straight to a static executable
with its own assembler and ELF/PE writers: no cc, no as, no ld and no VM at
run time. The compiler is written in Y; a generated C seed (`bootstrap/ycc.c`)
lets you build it from nothing but GCC.

The same compiler builds:

- **Linux** x86-64 (the default) and AArch64 ELF executables,
- **Windows** PE32+ executables (`--target=win`),
- **Shared libraries** for Linux and Windows (`--shared`), with explicit
  C exports and a [native loader for Y programs](docs/book/std-ffi.md),
- **macOS** UI projects for Apple Silicon (`--target=macos`), linked on a Mac
  with the [Apple Command Line Tools](docs/TARGETS.md#apple-silicon-ui-projects---targetmacos),
- **WebAssembly** modules for Bun or a web page (`--target=web`), with a
  JavaScript host that behaves like a small Linux kernel,
- freestanding **kernel images** (`--target=kernel`), and with them **Y-OS**, a small
  Unix-like operating system written in Y (`os/`).

## Quick start

Requirements: Linux x86-64, GCC and the Boehm collector (`libgc.so.1`, e.g. the
`gc` / `libgc1` package). QEMU, Bun and Tectonic are only needed by
some of the optional targets and test suites.

```console
$ make            # GCC builds ./cycc from the generated C seed
$ make ycc        # cycc builds ./ycc, which must reproduce itself byte for byte
$ printf 'println("hello, world");\n' > hello.y
$ ./ycc hello.y -o hello && ./hello
hello, world
$ ./ycc run hello.y
hello, world
```

Run `make clean-bootstrap-check` in a Git checkout to verify an offline build
from the tracked seed in a temporary archive of HEAD.

A built `ycc` is self-contained: the standard library and the runtime travel
precompiled inside the binary, so you can copy it anywhere.

## Output and statement boundaries

Use `print` for a prompt and `println` to finish a line. The same pair on
stderr is `eprint` and `eprintln`. When migrating older programs, change
line-ending `print` calls to `println`, then replace `puts` with `print` and
`eputs` with `eprint`.

```y
while true {
    print("Name? ")
    let name = readline()
    if name == none { break }
    println(f"Hello, {name!}!")
}
```

This loop needs no garbage collector. A newline separates complete
statements when the next line starts a new one. Calls, indexing and operators
can still continue on the next line. Use `;` to force a boundary.

Strings that outlive a loop turn need no collector either. The compiler frees
one when the variable or array element holding it is overwritten or removed,
or when its function returns:

```y
let recent: [str] = []
for i in 0..1000 {
    recent.push(i as str)
    if recent.length > 3 { recent.shift() }
}
println(recent)
```

The compiler adds a collector to a program only when it cannot prove that all
repeated allocations are reclaimed this way, as with a growing list of records
that hold strings. `--gc=never` makes that an error instead.

## The language

Y is deliberately small: `let`/`def`, structural records, maps, homogeneous
arrays, options, pointers, closures, unions with `match`, threads, and
compile-time code generation with `#{ … }#` meta blocks.

```y
// Array methods mutate the array. + builds a new array.
let xs = [1, 2, 3];
xs.push(4);
xs.unshift(0);
for x in [9, 10] { xs.push(x); };
let ys = xs + [11];

// the target of an assignment is evaluated exactly once
let grid = [[1, 2], [3, 4]];
let f = def() -> long { println("called"); 0 };
grid[f()] += 1;       // f() runs ONE time

// records and arrays are reference values
let r = { nums: [1, 2] };
let s = r;
s.nums += 3;          // r.nums sees it

// Map lookup returns an option that is empty if the key is absent.
let counts = {"apples": 3};
println(counts["pears"]);

// there is no null: `none` is the empty option, `x!` unwraps
let a: long? = none;
println(a == none);

// Implicit conversions are lossless. Choose how to handle loss explicitly.
println(300 as byte);    // 44: keep the low eight bits
println(300 to byte);    // none: 300 does not fit
if let long n = "42" to long { println(n as str); };  // 42
```

Memory is managed without a collector where the compiler can prove allocation
lifetimes: temporary work gets its own regions and strings are freed by their
owner. A program it cannot prove gets a collector, or an error with `--gc=never`.

New to Y? Start with [the Handbook](docs/book/SUMMARY.md). Follow the
[practice projects](docs/book/practice-tickets.md), look up a
[standard library module](docs/book/12-targets-and-stdlib.md) or trace a
[program through the compiler](docs/book/compiler-front-end.md).
The interactive Handbook & Reference on GitHub Pages includes searchable
API declarations, [example project sources](docs/book/example-projects.md)
and a matching browser compiler. Build the same site and
an offline HTML book with `make book-web`, check examples with `make book-check`,
or build the Handbook PDF with `make book-pdf`. See [the build guide](docs/book/)
for the lightweight `make book` alternative. The [formal reference](docs/src/)
is also available separately as a PDF via `make docs`.

## Learning how the compiler works

If you have never written a compiler before, start with the tour in
[`docs/compiler/README.md`](docs/compiler/README.md). It shows the complete
pipeline and points at the file for each phase. Then follow
[`docs/compiler/walkthrough.md`](docs/compiler/walkthrough.md), which traces one
small program from source text to tokens, AST, types, IR, assembly, machine
bytes and an ELF.

You can inspect the same stages without a debugger:

```console
$ ./ycc --dump=tokens  hello.y
$ ./ycc --dump=ast     hello.y
$ ./ycc --dump=renamed hello.y
$ ./ycc --dump=types   hello.y
$ ./ycc --dump=ir      hello.y
$ ./ycc --emit=asm     hello.y
```

The recommended source order is `resolve.y` -> `lexer.y` -> `ast_schema.y` ->
`parser.y` -> `infer_params.y` -> `rename.y` -> `types.y` -> `ir_schema.y` +
`ir.y` -> native code generation -> `asm.y` -> `elf.y`. The generated
AST/type/IR/dispatch references live in
[`docs/compiler/generated/`](docs/compiler/generated/); rebuild them with
`make compiler-docs` and check them with `make compiler-docs-check`.

## Usage

```text
ycc [OPTIONS] FILE
ycc run [OPTIONS] FILE [-- ARG...]
ycc check [OPTIONS] FILE
ycc test [--filter TEXT] [--progress MODE] [--color=MODE] [--json] [FILE|DIR...]
ycc fmt [--check] FILE|DIR...
ycc lsp [--stdio] [--root DIR] [-W] [--std=source]
ycc upgrade [--check] [--tag=TAG] [--force]
ycc build [OPTIONS] [DIR]
ycc vendor [DIR]
```

`./ycc -h` prints every option. The most useful:

| option | what it does |
|---|---|
| `-o PATH` / `--output=PATH` | the output file or directory |
| `--target=linux\|win\|macos\|kernel\|web` | the OS to build for (default `linux`) |
| `--arch=x64\|aarch64` | the instruction set (Linux defaults to the host; Windows and kernel use x64, macOS uses AArch64) |
| `--shared` | write a Linux `.so` or Windows `.dll` exporting the entry file's `cabi` functions |
| `--header=PATH` | also write a C header for `--shared` |
| `--emit=asm\|source\|wasm\|wat` | assembly, expanded source, the wasm module, or a wasm listing (default: an executable, a web site or a macOS project) |
| `--dump=tokens\|ast\|renamed\|types\|owned\|lifetime\|ir\|ir-opt` | print a compiler stage to stdout (writes no executable) |
| `-O speed\|size` / `--optimize=` | the one optimization goal (speed by default) |
| `-g` / `--debug` | symbols, DWARF line tables and section headers for gdb, perf and valgrind |
| `-W`, `--warnings=none\|default\|extra\|all\|fix` | diagnostics, and safe lint fixes applied in place |
| `--gc=auto\|never\|always\|stress\|poison` | a collector only where the lifetime proof needs one (default), an error there instead, a collector always, one that runs at every allocation, or `never` with freed strings overwritten (for debugging) |
| `-p` / `--pack[=METHOD]` | a self-decompressing executable |
| `--ob[=MODE]` | an obfuscated, sealed and encrypted executable (Linux and Windows) |
| `--time` | a per-phase timing table |
| `-V` / `--version` | print the compiler version |

## Projects and packages

A project is a directory with a `y.toml`:

```toml
[package]
name = "app"                  # required
lib = "src/lib.y"             # optional: what importers of app get

[bin]                         # the programs: build/app from src/main.y
app = "src/main.y"

[dependencies]
json = { path = "../json" }
http = { git = "https://example.com/http.git", rev = "v1" }
```

`ycc build` compiles every package once and caches its object until its
source, the compiler, or an interface it depends on changes. Git dependencies
are pinned in `y.lock`; `ycc vendor` copies them into `vendor/`.
`ycc build --target=web` writes a deployable site.

To build for several platforms, toggle choices with Space in `ycc config`,
or use `ycc config set build.target linux,win` and
`ycc config set build.arch x64,aarch64`. The equivalent `y.toml` settings are:

```toml
[build]
target = ["linux", "win"]
arch = ["x64", "aarch64"]
```

`ycc build` writes `build/linux-x64/`, `build/linux-aarch64/` and
`build/win-x64/`, skipping the unsupported Windows ARM pair. Single-platform
builds keep their usual paths. Omit `arch` for each target's default.
`--target` and `--arch` each override just that setting. `ycc check` checks
all selected pairs; `ycc run` uses the host pair and fails if it's absent.

Run `ycc fmt src` to format Y files recursively in place, `ycc fmt --check src`
to list differences without writing, or `ycc fmt -` to format stdin to stdout.
The formatter refuses lexical errors and meta blocks.

For editor support on Linux, install `y-lang.vsix` from the same GitHub release
and put `ycc` on PATH. The [VS Code extension](src/tools/lsp/vscode-y-lang/README.md)
starts `ycc lsp`. Other editors can use that command over stdio. The server
accepts incremental edits and provides workspace symbol search, semantic
highlighting, inlay hints, cross-file references, rename and code actions.

Run `ycc check FILE` to get the compiler's type, lifetime and lint diagnostics
without an executable. Add `--diagnostics=json` for JSON Lines on stderr with
diagnostic codes and source positions. `--dump=lifetime` shows allocation
effects at their calls and the regions that enclose them. `--no-meta` rejects
compile-time generators.
`--no-raw` also rejects direct raw-memory operations and assembly declarations
in project source. The standard library supplies the target-specific operations
behind checked APIs such as `fs.read_into`.

`ycc build --locked` requires a commit and source tree digest in `y.lock` for
every Git dependency. `--offline` uses verified local sources and disables
fetching. Both options leave `y.lock` untouched. Run `ycc build` online to
upgrade older commit-only locks. Add `--build-plan` to see the resolved source
paths, library and package interfaces, and cache decisions. On hosted builds
with bundled std, edits can reuse checked facts and emitted code for individual
functions. `--build-plan` shows the reuse counts; `--no-cache` bypasses both
cache reads and writes.

Use `import std.fs;` to load the standard `fs` module when a local `fs.y`
shadows it. Use the module as `fs` in expressions and types.

## Examples

`examples/` holds larger programs written in Y; build one with
`./ycc examples/NAME/NAME.y -o NAME`. The [UI gallery](examples/ui/gallery.y)
shows controls on Wayland, X11, Win32, AppKit and the web. Run it with
`./ycc run examples/ui/gallery.y`. For a form that keeps its state across
pages, see the [workspace](examples/ui/workspace.y). A small window needs
only a frame loop:

```y
import std.ui;

let count = 0;
while ui.frame() {
    ui.title(f"Clicked {count} times")
    if ui.button("Click me").primary().clicked() { count++ }
}
```

[![The Pulse dashboard in the dark theme](docs/ui.png)](examples/ui/pulse.y)

[Evening study](examples/scene/main.y) embeds a camera in the UI and a
working UI on a monitor in the room. Click the monitor to change the lamp,
then stand up the book to block it. This requires a [graphics device](docs/book/std-gfx.md#choose-a-device)
on Linux x86-64. Use X11 for the interactive version, or capture a frame
without a desktop:

```console
$ ./ycc run examples/scene/main.y
$ ./ycc run examples/scene/main.y -- --capture study.png
```

[Paint](examples/paint/README.md) uses the image, drawing and window APIs
without raw memory access. Its headless check exercises all six tools:

```console
$ ./ycc build --no-raw examples/paint
$ examples/paint/build/paint --check --out examples/paint/build/paint-check.png
```

The toolkit CLI has a manifest that selects `gc = "auto"` and bounds file and
stdin input at 16 MiB. The byte-count example uses one reusable buffer and
builds with either memory mode. The configuration example reads at most
one MiB, reports file and JSON errors on stderr, and validates a named field.

```console
$ ./ycc build examples/toolkit-cli
$ examples/toolkit-cli/build/toolkit --help
$ examples/toolkit-cli/build/read-config examples/toolkit-cli/data/config.json
$ ./ycc --no-raw --gc=never run examples/toolkit-cli/count_bytes.y -- README.md
```

| example | what it is |
|---|---|
| `bignum` | arbitrary-precision integers and a calculator |
| `cube` | a rotating wireframe or shaded cube in the terminal |
| `donut` | the spinning ASCII torus |
| `editor` | a vi-style modal terminal editor |
| `httpsrv` | an HTTP server with a live dashboard, and its client |
| `life` | Conway's Game of Life |
| `mandelbrot` | a threaded Mandelbrot explorer |
| `paint` | a desktop painting app with a 960x600 RGBA canvas and PNG output |
| `perft` | chess move-tree counting over a pool of threads |
| `raytracer` | a reflective ray tracer in a terminal framebuffer |
| `scene` | an interactive 3D room with a physical UI, shadows and indirect light |
| `toolkit-cli` | base64, CSV and JSON tools (`toolkit_cli.y`) |
| `x11` | the X11 wire protocol over a raw socket, no Xlib |

`make os && make run-os` boots Y-OS under qemu with these programs in `/bin`
(`make run-os-gui` for the graphical desktop).

## Repository layout

| path | contents |
|---|---|
| `src/y/` | the compiler (`ycc.y` is the driver) and its runtime assembly (`arch/`) |
| `src/y/std/` | the standard library (`fs`, `net`, `http`, `tls`, `json`, `regex`, `ui`, `tui`, `math`, …) |
| `src/web/` | the JavaScript host for `--target=web` |
| `src/c/`, `bootstrap/`, `tools/bootstrap/` | the generated C seed and its runtime (`PORTING.md`); `src/c/ui_macos.*` hosts native Mac windows |
| `src/y/lsp/` | Integrated language server and formatter |
| `src/tools/lsp/` | VS Code extension and editor tests |
| `src/tools/ytest/` | `ytest`: test framework, suites, fuzzers and benchmarks |
| `src/tools/bookgen.y`, `src/tools/book_api.y` | Handbook, formal reference and standard library API generator |
| `os/` | Y-OS: kernel modules, userland, filesystem builder |
| `docs/` | `book/` (Handbook Markdown), `src/` (Reference LaTeX), `web/` (unified site shell), `TARGETS.md`, and `compiler/` |
| [`docs/scene/`](docs/scene/README.md) | `std.scene` design, working prototype, limits and acceptance criteria |
| `examples/` | example programs |
| `test/`, `bench/` | test corpora and benchmarks |
| `tools/` | Y bootstrap generator, compiler probes, semantic oracle, web fuzzer and release tools |

## Building and testing

```console
$ make help             # development targets
$ make ynew             # current native compiler, with a self-compile check
$ ./ynew check          # check the root y.toml project
$ ./ynew build          # build the unpacked compiler at build/ycc
$ ./ynew test           # run compiler units; --filter selects individual cases
$ make dev SUITES=ycc-units  # same units in parallel with memory limits
$ make bootstrap-update # after compiler changes: regenerate and verify the C seed
$ make release-check    # pre-push: clean build, CI checks, site and release assets
$ make fixture MATCH=json  # matching native fixtures, using current sources
$ make dev SUITES=net   # selected suites using the native compiler
$ make test             # fast suites
$ make test-slow        # slow suites
$ make test-all         # both groups
$ ./ytest list          # the suite names; ./ytest port native runs a subset
$ make semantic-oracle  # independent native and web semantic checks
$ make web-release      # the compiler for web pages, built and checked
$ make compare MATCH=hello # paired cold compile, runtime and code changes
$ make compare MODE=calibrate MATCH=hello # compare the current compiler to itself
$ make bench-project    # cold, unchanged, private, interface and entry edits
```

Run standalone Y tools from the root with `./ycc run path/to/tool.y -- args`.
The development targets use `./ynew run` to test current sources. See
[test/SUITES.md](test/SUITES.md) for focused checks and fixture regeneration.

`make test` initializes `refs/ycc.ref` from `./ycc` only when the reference
is missing. `make dev` does not need a reference. Some suites need
extra tools (qemu for `kernel`/`os`/`aarch64`, Bun for `web`, an X server or
Xvfb for `gui`) and skip without them. Windows executables are tested on a
real Windows machine ([PE gates and VM startup](docs/TARGETS.md#running-the-pe-gates-on-the-device-lab-vm)).

Set `YMEM_KB` to opt into a per-command address-space limit in `ytest`.

`make release-check` checks the pending tree, not just HEAD. It requires
Git, tar, unzip and Bun in addition to the build tools. A passing `master` push
publishes the tested binaries, browser compiler, extension and Handbook.
See [PORTING.md](PORTING.md) for the seed, versions and local release checks.

The project benchmark uses GNU `time` to measure wall time, peak RSS,
executable size and reuse for cold builds, unchanged builds and edits.
It compares each result with `--no-cache` outside the timed sample.

## Contributing

`AGENTS.md` is the contributor guide: the workflow, the code style, the
development loop (`make ynew ytest`, `make rebless`) and the measurement
policy. `PORTING.md` covers the C seed and how to refresh it.

## License

MIT; see `LICENSE`.
