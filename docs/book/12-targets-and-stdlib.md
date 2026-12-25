# Standard Library & Targets

`ycc` ships with a bundled standard library and compiles the same Y source to native executables, the web, or bare-metal kernels.

## Standard library overview

Standard units travel precompiled inside `ycc` (pass `--std=source` to compile them from source instead). Common modules include:

- **Files & OS:** `fs`, `path`, `io`, `env`, `args`, `process`
- **Data & text:** `json`, `regex`, `utf8`, `zlib`, `bigint`, `struct`
- **Networking & crypto:** `net`, `http`, `tls`, `crypto`, `x509`, `url`
- **Algorithms & testing:** `algo`, `sort`, `collections`, `math`, `random`, `sync`, `test`
- **Graphics & UI:** `tui`, `ui`, `draw`, `img`, `color`, `audio`, `web`

```y,runnable
import path;
let p = path.join("docs/book", "01-getting-started.md");
println("dir:", path.dirname(p));
println("base:", path.basename(p));
println("ext:", path.extension(p));
```

## Targets

Switch targets with `--target=`:

- **`--target=linux`** (default): Static x86-64 or AArch64 (`--arch=aarch64`) ELF executables.
- **`--target=win`**: Static Windows PE32+ executables.
- **`--target=web`**: WebAssembly module plus a JavaScript host that emulates POSIX I/O, terminal, windows, and audio in the browser or Node.
- **`--target=kernel`**: Freestanding kernel images, used to build Y-OS (`os/`).

For the complete formal specification of every construct, builtin, and target ABI, continue into **Part V — Language Reference** in the sidebar.
