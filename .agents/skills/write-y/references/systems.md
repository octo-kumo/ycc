# Projects and systems

## Formatting and editors

- `ycc init [DIR]` creates `y.toml`, `src/main.y` and a missing `.gitignore` without prompting. `-i` opens settings afterwards. From the root, `ycc check` validates the manifest, packages and binaries without writing objects. `ycc run -- args` runs the single binary or the one named after the package. `ycc fmt` formats the project, skipping generated and dependency directories.
- `ycc config` opens an inline settings editor. Use `-p` for the project or `-u` for personal preferences; `list`, `get KEY`, `set KEY VALUE` and `reset KEY` work without a terminal. `ycc config set build.optimize size` changes `y.toml`. `ycc config set diagnostics.format context` changes only `$XDG_CONFIG_HOME/ycc/config.toml` (default `~/.config/ycc/config.toml`). The CLI overrides the owning file. Use quoted strings in both files.
- Terminal diagnostics are compact by default. `-c` shows surrounding lines, `-r` includes help. `--diagnostics=short` is one line; `ycc check --diagnostics=json` is for tools. `NO_COLOR` disables colors and terminal hyperlinks. `ycc build -s` shows file contributions; `--stats=full` expands them, `-q` suppresses success messages.

- `ycc fmt app.y` rewrites in place. A directory is recursive. `ycc fmt --check src` lists differences without writing. `ycc fmt -` uses stdin and stdout. Meta blocks and lexical errors prevent formatting.
- `ycc --version` (`-V`) prints the embedded compiler version. `ycc upgrade [--check] [--tag=TAG] [--force]` checks or replaces the running binary from GitHub releases (`octo-kumo/ycc`) over verified HTTPS, checks SHA-256 and executable header, smoke-tests the download, and swaps in place.
- On Linux start `ycc lsp` over stdio. Use `--root DIR`, `-W` for extra warnings and `--std=source` for local std changes. For VS Code install the release's `y-lang.vsix`. Set `y.lsp.serverPath` to the compiler executable if it is outside PATH.
- The server accepts incremental UTF-16 edits. Workspace symbols include unopened Y files. Find References and Rename Symbol follow imports and use open buffers. Rename supports variables, parameters, functions and receiver methods. Review edits before applying them, especially around generated code.
- Diagnostics read `gc`, `harden` and `src` under `[package]` and the `[defines]` table from the nearest `y.toml`. VS Code reports saved manifest changes to the server. Use matching flags for standalone `ycc check file.y` and `ycc run file.y`.
- Completion and hover cover builtins (including `range`, `type(T)` and `readline`), keywords, built-in types, `import ` / `import std.` modules, exported unit types, packed generic std templates, maps, sets, arrays, unions of records, and chained member access (`a.b.`). `test {}` and named `test name {}` blocks are type-checked, outlined and highlighted alongside code. Hover also shows inferred `noalloc` promises on functions. Semantic tokens classify keywords, contextual keywords, built-in types, enum members, type parameters, numbers and f-string expressions directly from `ycc lsp`, so upgrading `ycc` updates editor highlighting and suggestions without upgrading the VS Code extension. Inlay hints show inferred types, inferred `noalloc` promises, and parameter names for literal arguments. Quick Fix can discard an unused binding or remove an unused import. Refactor can insert an inferred type or `noalloc`.

## Modules and builds

For compiler maintainers, `make release-check` requires Linux x86-64, GCC, libgc, Git, GNU make, tar, unzip and Bun on `PATH`. It checks the pending tree in isolation. `make bootstrap-check` compares the generated C and source manifest; `make bootstrap-update` refreshes them. `RELEASE_FULL=1` adds the Linux/PE port audit without replacing the working checkout's comparison compiler.

In a compiler checkout, `make compare` compares `BASE` and `NEW`. Use `MATCH=hello` or `FILES="bench/y/hello.y"` to focus, `MODE=calibrate` for NEW against itself, `MODE=full` for warm builds, correctness and profiles (requires GNU time and Valgrind), and `MODE=history` for past complete runs. Positive deltas mean more time, work or bytes. Inspect the paired interval, not just the two column medians. Raw results live under `_check/compare/`.

- Each import/export occupies its own line. Prefer `import util;` for sibling util.y with qualified `util.f`, `util.T`. Lookup checks package, sibling, project source roots, std. `import std.math as m;` bypasses local files. `import { gcd as common, isqrt } from std.math;` binds only selections.
- `import { Point } from "./geo.y";` selects by relative path. `import geo from "./geo.y";` shares the file namespace and can collide. Modules initialize once before use. `export { Point, origin };` limits visibility, lists combine, default all. `embed HELP from "help.txt";` embeds a file as a str constant.
- Minimal `y.toml` beside main.y, then `ycc build` → `build/demo`.

```toml
[package]
name = "demo"

[bin]
demo = "main.y"
```

- Optional under `[package]` — `lib = "lib.y"`, `src = ["src"]`, `gc = "auto"`. Under `[dependencies]` use `tools = { path = "../tools" }` for a package named tools with a lib, then `import tools;`. Package globals are read-only to importers. `ycc vendor` copies dependencies. `ycc build --locked --offline` requires pinned Git deps available locally.
- `ycc build` caches package objects, entry IR and executable images under `build/obj`. Private dependency edits can reuse entry IR but still relink. `ycc clean [DIR]` clears project caches, not outputs. Standalone compilation and `ycc run` share images under `$XDG_CACHE_HOME/ycc/images` (default `~/.cache/ycc/images`); use `ycc cache stats` or `ycc cache prune`.
- `--build-plan` shows cache decisions; `--no-cache` bypasses reads and writes. A `resolve hit` reuses imports after checking file contents, embeds and missing candidates such as target overlays. Units with meta blocks run their generators every time. Hits replay warnings. `--std=source` bypasses resolution, image, entry and per-function reuse; warning levels, consumed std interfaces and generic templates participate in package keys.
- `functions skipped (large unit)` means the expanded unit exceeds 131,072 numbered nodes. It still uses whole-unit and image caches.
- With bundled std, editing a package or local import can reuse work inside a rebuilt unit. `functions` reports hits/queries for emitted IR, types, escape and lifetime analysis. Counts can differ: some definitions need fresh checking and recursive groups can require multiple visits. On an image hit, `materialize skipped` means the compiler didn't unpack the link bodies. `already loaded` means it needed the objects earlier, for example to rebuild a missing summary.
- `--optimize=speed` is the default. `--optimize=size` selects size-oriented rewrites for the output architecture at link time. Use `--dump=ir-opt` to inspect the result.
- Optional `[build]` defaults in `y.toml`: `optimize`, `target`, `arch`, `debug` and `warnings`. `gc` and `harden` stay in `[package]`. Never put `[diagnostics]` or `[output]` preferences in a project.
- `target` and `arch` accept a string or a nonempty array of distinct strings. `ycc config set build.target linux,win` and `ycc config set build.arch x64,aarch64` select three compatible pairs. `ycc build` puts them in `build/linux-x64/`, `build/linux-aarch64/` and `build/win-x64/`. `auto` follows each target, including wasm32 for web. A single platform keeps its normal output path.
- Linux default, `--arch=aarch64` for Linux ARM, `--target=win` for PE, `--target=web --web=single=true -o demo.html` for a page. If web assets are missing from the pack, provide matching `src/y/arch/` and `src/web/` beside ycc.
- `--strip-assert-source` omits generated locations and source excerpts at native link time, not explicit messages or checks. Use when compiling source, optionally with `-Osize` and `--pack`, not with `--ob`.
- `--pack[=dynamic|fixed|lz|store]` wraps a single program or existing executable. On Linux the launcher uses a memory file. On Windows x64 it runs a temporary copy as a child, preserving the command line, environment, working directory and exit status. Use a separate output name and avoid dependencies on the executable directory.
- `ycc run --target=web demo.y` finds Bun on `PATH` or via `BUN=/path/to/bun`. Generated web launchers use `bun` on `PATH`. `std.web.platform()` reports `"bun"` for the command-line host, `"browser"` for a page and `""` off the web.
- `ycc --target=macos -o Demo demo.y` writes an Apple Silicon project, not a Linux executable. On macOS 12 or newer with Apple Command Line Tools: `make -C Demo -f ui_macos.mk` then `Demo/app`. This host is for single-threaded UI programs (AppKit, Metal or Core Graphics); it does not provide Linux raw syscalls, processes or networking. `target.os` and the overlay suffix are `macos`.
- `target.os` and `target.arch` identify the build (e.g. "windows", "x64"). A sibling `mod.web.y` or `mod.win.y` can replace `mod.y` functions with matching headers. Use the target spelling: `win` even though `target.os` is `"windows"`, and `linux` on either Linux architecture. `import std.web;` exposes `web.available()`, `param(name)` → str?, `log(s)`, `fetch(url)` → [byte]?, `download(name, bytes)` → bool. Only files under `env.get("HOME")` outlast a tab; `web.persist()` → bool waits until they are stored, and is false off the web. Freestanding `--target=kernel` uses std.kernel, no hosted I/O.

## Lifetimes

- Memory needs no flag (`--gc=auto` is the default). A program whose repeated allocations are all proved reclaimed has no collector in it. Any other single-threaded program, and every threaded one, gets one. Write naturally first: lists of records with strings in them, maps and closures are fine. The rules below are what `--gc=never` insists on.
- A string kept past a loop turn is freed when its owner (an outer variable or a `[str]`) is overwritten, removed (`pop`, `shift`, `remove(i)`) or goes out of scope, so `xs.push(i as str)` in a loop needs no collector. "this string would have two owners" (only under `--gc=never`): store a copy, `xs.push(last[:])`, or hand it over by assigning a new one before reading it again, `xs.push(cur); cur = ""`. Only strings in variables and string arrays of a whole program: records, maps, options, other arrays, replacing the array itself (`a = []`), packages and threads still follow the next rule. `--dump=owned` shows the frees; `--gc=poison` overwrites freed strings to debug one.
- Temporary work is reclaimed automatically when provable. If `--gc=never` rejects a program, inspect `ycc --dump=lifetime main.y` for repeated allocations, escaping references or unknown callbacks. Reuse storage. Scope an iteration's scratch, returning only scalars or already-owned references.

```y
let total = 0;
for line in ["3 7", "8"] {
    region {
        for word in line.split(" ") { total += (word to long) ?? 0 }
    }
}
println(total) // 18
```

- The checker follows calls inside loops. A helper can use temporary data and pass a scalar to a second helper that grows an outer array. Here the split words die before the append. Keeping the words in the outer array would extend their lifetime. A callback you pass to a package or std function counts as your own code: `ui.row(() => { ... })` is as provable as its body.

```y
def save(counts: [long], n: long) -> void { counts += n }
def count_line(counts: [long], line: str) -> void {
    let words = line.split(" ");
    save(counts, words.length)
}
let counts: [long] = [];
for line in ["red blue", "green"] { count_line(counts, line) }
println(counts) // [2, 1]
```

- For counts, `counts[key] = (counts[key] ?? 0) + 1` can avoid allocating an option box on each read. A local `long?` from a map lookup used only for presence checks and unwrapping keeps the value from the time of the read, even if the entry changes.
- For several appends, read the scalar results before growing the destination. The compiler can release the temporary storage after the last read, even when several numbers are used later. A small loop-local `[long]` literal read only at constant in-bounds indices can use individual slots without a region. Aliasing, writes and captures keep the array representation.

```y
let out: [long] = []
for i in 0..3 {
    let row = [i; 1024]
    let first = row[0]
    let last = row[1023]
    out += first
    out += last
}
println(out) // [0, 0, 1, 1, 2, 2]
```

- A region includes allocations in callees. No escaping its data, growing outside collections, spawning, forking or unknown calls. `heap { ... }` inside allocates outside the region. String `join`, `from_bytes` and scalar array slices copy their data. A slice of `[str]` still shares its strings. For a bounded command `region { exit(main(argv())); }` as the sole action in a top-level region retains shared state until exit. Repeated helpers can still get shorter automatic regions. Close OS resources in every mode.
- Mark functions with effect promises before `->` (or `{`): `noalloc` (`N`, zero heap allocation), `deterministic` (`D`, no I/O/clock/env/random), `pure` (`P`, implies `D` + no observable mutation), `compute` (`C`, implies `D` + `N` + GPU-kernel-safe types/ops), and `total` (`T`, no traps/panics/exit/OOB/div0/unwrap `!`, no `while`/C-style `for`/unbounded recursion; finite `for i in lo..hi` and `for x in xs` allowed). `ycc --dump=lifetime` shows inferred promises. The compiler can eliminate unused calls that are both pure and total. Option-returning array `pop`, `shift` and `peek` can allocate. In-place array writes (`a[i] = v`, 1-arg `remove`, `index`, `foreach`/`all`/`some`/`reduce`/`sort` with `noalloc` callbacks), traps and `exit` are allowed under `noalloc`.
- `clock_us()` monotonic intervals, `time_us()` epoch, `sleep(ms)`. Measure `heap_used()` deltas, `memstat.report()` for details.

## Concurrency

```y
let ready = sem(0);
let t = spawn { post ready; 42 };
wait ready;
println(join t)
```

`spawn` shares captures. Join before program end. Guard shared mutations and reads via `let m = mutex();`, `lock m { ... }` or nonblocking `try_lock m { ... }` → bool. `wait_for(ready,ms)` → bool consumes a permit on success. On mutable `[i32]`/`[u32]`/`[long]`/`[u64]`, `atomic_add(a, i, v)`, `atomic_cas(a, i, expected, desired)`, `atomic_min(a, i, v)` and `atomic_max(a, i, v)` return the previous element. For external programs see [process](io.md).

### N-core CPU (`std.par`) and GPU compute (`std.gpu`)

- `import std.par;` provides `par.threads()`, `par.each(lo, hi, f)` and persistent pools: `let p = par.pool(n)` (`0` = auto), `p.for_range(lo, hi, f)`, `p.for_2d(w, h, f)`, `p.scope(sc => { sc.spawn(() => ...); })`, then `p.close()`. Use [array views](sequences.md#arrays) for grids; pass width first to `for_2d` but use `grid[y][x]`. Pipeline stages are eager: `par.arr(xs).filter(...).map(...).sort().reduce(...)` or `.collect()`. Use `par.map_to<T, U>(pa, f)` / `par.reduce_to<T, U>(pa, init, op, combine)` for type-changing steps.
- `par.arr(xs).scan(seed, op).collect()` gives inclusive prefixes; `.scan_exclusive(seed, op)` starts with seed and excludes the current element. Use a pure associative op. For mutable accumulators use `par.reduce_with<T, U>(pa, () => fresh, step, combine)` with a fresh neutral value per block, not one shared record or array.
- `import std.gpu;` compiles a `compute` function to CPU group code, Vulkan SPIR-V and WebGPU WGSL. Use `gpu.kernel(gpu_kernel(fn, lx, ly, lz))` with constant positive dimensions, or omit them for `64, 1, 1`. `gpu.default()` requires hardware. `gpu.cpu(n)` runs the same descriptor on a CPU pool, including barriers with one worker. Only `program.raw` can be stored; a raw shader lacks a CPU entry.
- Pass a leading `w: WorkItem` to the compute entry only, not to dispatch. Use `w.global_x()`, `local_x()`, `group_x()`, `size_x()` (and y/z axes) on this receiver. x is fastest, so index as `grid[y][x]`. Guard **memory**, not barriers, in the rounded-up last group. Use `let tile = w.shared_f32(64)` (also i32/u32) at top level and `w.barrier()` between phases. Barriers must be unconditional or inside a uniform range loop. Never return or capture w.
- `gpu.devices()`, `gpu.open(idx)`, `dev.upload_f32`/`i32`/`u32`, `dev.alloc_*`, `dev.batch()`, `bt.dispatch` / `dispatch_2d` / `dispatch_3d` (logical extents), `bt.barrier()` **between dispatches**, `bt.submit()`, `fence.wait()` / `poll()`, `buf.read_*()`, `buf.free()` and `dev.close()`. `copy_to`, dispatches and `wait` return `Result<void, gpu.Error>`. Pipelines take scalar compute functions **without** WorkItem: `buf.map_f32(try gpu.kernel(gpu_map_kernel(f)))`, `filter_f32`, `sort_f32()`, `reduce_f32`.
- Without imports, `let a = try xs.view([rows, -1])` gives `View[long; 2]` for long elements and errors with `ShapeError`. Shapes are literals or fixed `[long; N]`. `a[0]` aliases row 0; `a[0][1]` reads or writes a single element. Use `a.at(y, x, pad)` or `a.clamped(y, x)` for boundaries. Reshape a subview with its own count. No resizing through a view or unchecked access after alias shrink.

### Typed raster stages (`gpu_raster`, `std.gfx`)

For [scene materials and skies](media.md) use `gpu_surface`, `gpu_sky` and `gpu_cloud` with `std.shader`. They check a single hook and its helper functions. The pair below supplies both stages of a standalone program instead.

On Linux x86-64, `try gfx.open()` prefers hardware EGL/GLES 3 and tries Vulkan before accepting software GLES. Pin a backend with `GFX_BACKEND=gles` or `GFX_BACKEND=vulkan`; `try gfx.open(backend: "vulkan", adapter: 0)` pins an explicit Vulkan loader index. Vulkan needs the driver and `libshaderc_shared.so.1`. Use `require: "hardware"` to reject software. Inspect `d.backend` and `d.driver`.

```y
type Four = value { x: f32, y: f32, z: f32, w: f32 }
type Vertex = value { position: Four, tint: Four }
def place(v: Vertex) -> Vertex { v }
def shade(v: Vertex) -> Four { v.tint }
let p = gpu_raster(place, shade)
assert p.layout == [4, 4] && p.vectors == 0 && p.samplers == 0
```

- `gpu_raster` generates GLSL ES 3.00 and binding metadata on native and web targets without a device. This is not a `compute` entry or a WebGPU draw call. Use two named top-level functions in the same compilation unit with explicit returns. Vertex attributes and links are nonempty `value` records with up to 16 fields each. Fields are `f32` or 2–4 component `f32` values named `x, y, z, w` in order, not `std.spatial` doubles.
- Match vertex output and fragment input names, order and widths. `position: Four` writes clip position but reads window coordinates in the fragment. Other fields interpolate. Return RGBA as `Four`. Use locals, field access, value literals, scalar arithmetic, comparisons, `?:`, `abs`, `min`, `max`, `clamp`, `sqrtf` and a final result. No mutation, allocation, loops, captures or user helper calls.
- Optional second argument: a uniform record of the same field kinds (up to 224 fields; record size limits still apply). Both stages must agree if both use it. Optional last fragment argument: `sample: (long, f32, f32) -> Four`. Call `sample(0, u, v)`; use literal slots 0–15 with no gaps.
- On a [graphics device](media.md), use `try d.raster(p)` and `try d.mesh(vertices, indices, p.layout)` with tightly interleaved `f32` attributes. Pass exactly `4 * p.vectors` floats (one four-float slot per uniform field) and `p.samplers` textures in slot order to `try target.draw(pipeline, mesh, uniforms, textures)`. Never sample the current target.

## Shared libraries and native calls

Build a single entry file with `ycc --shared --header=calc.h calc.y -o libcalc.so` (Linux x64, or add `--arch=aarch64`) or `ycc --shared --target=win calc.y -o calc.dll` (Windows x64). No host C toolchain is required. Only explicitly named top-level functions are C exports. Ordinary `export` is for Y imports.

```y
cabi "calc_add" def add(a: i64, b: i64) -> i64 { a + b }
```

Load only trusted code. Match the exact C declaration, never a variadic one: the OS checks the name, **not** the signature. This Linux example requires glibc 2.34+. Use absolute paths for private libraries.

```y
import std.ffi;
type Abs = (i32) -> i32;

def run() -> Result<i32, ffi.Error> {
    let lib = try ffi.open("libc.so.6")
    defer lib.close()
    let abs = ffi.bind<Abs>(try lib.symbol("abs"))
    abs(-42)
}

match run() {
    { value: n } => println(n),
    { error: e } => eprintln(e.operation, ": ", e.message)
}
```

- Use fixed integers (`long` is int64), `bool`, `f32` (C float), `float` (C double), borrowed raw pointers, `void` results or `packed` records by value (marshalled to naturally aligned C structs). Pointers get no conversion. Prefer caller-owned buffers plus lengths. Keep managed values in a private `new ffi.Handles<T>()` table with `add`, `get`, `remove`.
- Register a closure with `let cb = try ffi.callback<F>(fn)`; pass `cb.address()`, unregister and join callers before `try cb.close()`. There are 32 slots per signature. Stop native workers and discard all bindings before `lib.close()`. A closed binding traps.
- Globals initialize on first entry. Native threads serialize per image but may reenter during a foreign call. Do not reenter exports during initialization. Don't mix with Y spawn/fork, `--no-raw` or `--ob`. Use default GC for allocating exports, callbacks and loading.

## Layout and generation

- On native x64, `let port = mmio(Regs, base)` borrows mapped, aligned registers as `MMIO[Regs]`. Use a `packed` integer layout, not managed fields or bit fields. Each scalar read or write is one volatile access, not a hardware fence or atomic. Do not use compound assignments. Ordinary `*Regs` is for RAM. `--no-raw`, Web and ARM reject MMIO. Hover shows offsets, widths, byte order and any fixed base.

- Prefer [struct](data.md) for binary I/O. Use `type Header = packed { size: u32be, flags: u8 };` for inline wire layout in declaration order. `sizeof(Header)`, `offsetof(Header, flags)`. `type Flags = bits u8 { ready, mode: 3, _: 4 };` starts at low bit. Avoid managed references in packed memory.
- `let p = &a[i];` gives `*T`, `*p` reads, `*p = v;` writes, `p + 1` steps one element. Never retain pointers across storage moves or return addresses of locals. Prefer checked std functions. `--no-raw` rejects direct raw operations, assembly declarations and meta in project code.
- Meta runs Y at compile time. `const MODE = #{ ycc_quote(ycc_define("MODE") ?? "dev") }#;` uses `-D MODE=prod`. Result becomes source text, so quote strings. Keep outside def/type bodies in a declarations-only module. Top-level effects also run during generation. `YCC.target` is the target (e.g. `"win"`), `YCC.os` the OS (`"windows"`), `YCC.arch` the architecture (`"x64"`). Inspect with `ycc --emit=source main.y`, disable with `--no-meta`.
- Write generated code as a quote, `${ code }$`, a `str` holding the code. `#{ expr }#` inside inserts text: `${ def get_#{name}#() -> #{type}# { #{value}# } }$`. Inside a literal of the quote the text is escaped, so `"#{name}#"` needs no `ycc_quote`. Inserts take strings, numbers, bools and enum cases; `join` arrays first. Quotes work in ordinary functions too.
- `type(Config)` describes a type: `.name`, `.kind` ("record", "enum", "array", "int", ...), `.fields` (`name`, `type`, `optional`), `.cases` (`name`, `fields`) and `.of` (element types). A declared type nested inside has only its name and kind. `import reflect;` names the results, as in `def printer(t: reflect.Type) -> str`.

```y
import reflect;
type Config = { host: str, port: long };
def printer(t: reflect.Type) -> str {
    let body = join(t.fields.map(f => ${ out += "#{f.name}#=" + v.#{f.name}# as str + ";"; }$), " ");
    ${ def show(v: #{t.name}#) -> str { let out = ""; #{body}# out } }$
}
#{ printer(type(Config)) }#
```

## Native hardening

- Opt in for hosted Linux or Windows with `ycc run --harden app.y` or `harden = "standard"` in the root `[package]` table. CLI settings replace the manifest value. `--harden=none` clears it.
- Standard selects `nx,pie,relro,clash,canary,cet,no-seh`. Strict adds `cfi,zero,heap,overflow,no-raw` and Linux `mdwe`. To change features, use a comma-separated list such as `--harden=standard,canary=all,zero,-cet`. Linux `nodump` is optional.
- `strict,-no-raw` permits trusted raw operations and meta. Signed overflow traps can change wrapping code. Packed std arithmetic keeps wrapping unless rebuilt from source with `--std=source`. Closure checks verify the entry and argument count.
- Use `--harden=strict,-mdwe` for Linux `--ob`. On Windows use `--harden=standard,-pie` for `fork`, which requires fixed addresses and an unguarded heap. Web and kernel builds reject enabled hardening.
