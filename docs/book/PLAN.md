# The Y Handbook — Book Plan & Sectionization

## Audience & Voice
- **Reader:** Someone who knows nothing about Y yet (and may be new to systems languages).
- **Voice:** Direct, calm, plain technical prose—clear explanations, concrete runnable examples, no filler or hype.
- **Relationship to the Reference:** The Handbook teaches concepts step by step with runnable examples. The formal Language Definition (`docs/src/*.tex`) stays intact as Part V of the same web site and continues building `docs/build/manual.pdf` via Tectonic.

## Architecture (Single Source of Truth)
1. **Handbook source:** `docs/book/SUMMARY.md` + `docs/book/01-*.md` .. `12-*.md` (Markdown with `y,runnable` fences).
2. **Reference source:** `docs/src/index.tex` + `docs/src/*.tex` (existing LaTeX manual, untouched).
3. **Unified generator (`src/tools/bookgen.y`):** Written in Y and compiled with the latest `ycc` release. Reads both `docs/book/` and `docs/src/`, builds the unified static site (`docs/build/site/`), and emits `docs/build/handbook.tex` for optional Tectonic PDF output.
4. **Browser execution:** Reuses the `ycc-web.js` GitHub Release asset protocol (`octo-kumo/ycc/releases/latest` in a sandboxed iframe + IndexedDB cache + `Yweb.serveProgram`).
5. **CI & Publishing (`.github/workflows/pages.yml`):** Downloads the latest released `ycc` binary, compiles `src/tools/bookgen.y`, verifies every `y,runnable` block in `docs/book/*.md` against `ycc`, generates `docs/build/site/`, and publishes to GitHub Pages.

## Complete Sectionization

### Part I — Basics
1. **01. Getting Started** (`01-getting-started.md`)
   - What Y is
   - Installing and building `ycc`
   - First program (`ycc run`, `-o`)
   - Projects with `y.toml`
2. **02. Values, Types & Conversions** (`02-values-and-types.md`)
   - Bindings (`let`, `const`) and inference
   - Scalar types (`long`, `int`, `u8`..`u64`, `i8`..`i64`, `float`, `bool`, `byte`, `str`, `bigint`)
   - String formatting (`f"..."`) and raw strings
   - Checked conversions (`to`) vs. casts (`as`)
3. **03. Control Flow & Expressions** (`03-control-flow.md`)
   - Expressions, blocks, and semicolons
   - `if` / `else` as expressions
   - Loops (`while`, `for i in lo..hi`, C-style `for`, `foreach`)
   - Cleanup with `defer`

### Part II — Data & Functions
4. **04. Arrays & Slices** (`04-arrays-and-slices.md`)
   - Homogeneous arrays and indexing
   - Copy (`+`) vs. in-place mutation (`+=`, `*=`)
   - Single-evaluation assignment targets
   - Fixed arrays (`[v; n]`), slices (`xs[lo:hi]`), and methods
5. **05. Records & Maps** (`05-records-and-maps.md`)
   - Structural records and type aliases
   - Reference semantics and aliasing
   - Record extension (`extends`) and generic constraints
   - Maps and structural equality
6. **06. Functions & Closures** (`06-functions-and-closures.md`)
   - `def`, return values, and default/named arguments
   - Methods (`def (r: Rec) name()`)
   - Closures and shared captures
   - Generics (`def f<T>(...)`) and tail calls

### Part III — Safety & Structure
7. **07. Options, Results & Unions** (`07-options-unions-and-errors.md`)
   - Options (`T?`, `some`, `none`, `!`, `if let`)
   - Error handling with `Result<T, E>` and `try`
   - Unions and `match`
   - `enum` and `distinct` types
8. **08. Modules & Packages** (`08-modules-and-packages.md`)
   - `import` and `export`
   - Project manifests (`y.toml`) and `ycc build`
   - Lockfiles (`y.lock`), `ycc vendor`, `ycc check`, and `ycc fmt`
9. **09. Memory, Lifetimes & Regions** (`09-memory-and-lifetimes.md`)
   - How checked lifetimes work (`--gc=auto` vs. `--gc=never`)
   - Explicit `region { ... }` scopes
   - `noalloc` promises
   - Reading `--dump=owned` and `--dump=lifetime`

### Part IV — Systems, Metaprogramming & Targets
10. **10. Concurrency & Low-Level Control** (`10-concurrency-and-pointers.md`)
    - Threads with `spawn` and `join`
    - Pointers (`&x`, `*p`), `packed` records, and `bits`
    - Hardening (`--harden`, `--no-raw`)
11. **11. Metaprogramming & Compiler Stages** (`11-metaprogramming-and-compiler.md`)
    - Compile-time code generation (`#{ ... }#`)
    - Build defines (`-D`) and `--emit=source`
    - Inspecting every stage (`--dump=tokens` .. `ir-opt`, `--emit=asm|wat`)
12. **12. Standard Library & Targets** (`12-targets-and-stdlib.md`)
    - Standard library tour (`fs`, `path`, `io`, `json`, `http`, `tui`, `ui`)
    - Native targets (Linux x86-64/AArch64, Windows PE32+)
    - WebAssembly target (`--target=web`)
    - Freestanding kernels (`--target=kernel`) and Y-OS

### Part V — Language Reference (Unified from `docs/src/*.tex`)
- Automatically included from `docs/src/index.tex` (12 chapters: Overview, Lexical structure, Syntax, Types, Expressions, Arrays, Records and maps, Functions/closures/options/pointers, Builtins, Errors and toolchain, Y-OS and yunix, Web target).
