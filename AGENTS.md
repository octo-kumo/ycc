# Y compiler

Maintain `src/y/` in Y. `bootstrap/ycc.c` and `bootstrap/sources.json` are generated; `src/c/` is the host runtime. Never discard `refs/` or replace the blessed comparison compiler (`refs/ycc.ref`) as a side effect of development.

## Finish every change ready to release

- For every task that changes the repository, finish with `make release-check` on the pending working tree. It runs the same clean bootstrap, tests, documentation and versioned packaging as CI, including new non-ignored files. Include new sources and both generated bootstrap files in the change. Report the result; do not call a failed or incomplete gate release-ready.
- After compiler, schema, linked std or bootstrap generator changes, run `make bootstrap-update` first. Never edit the generated files by hand or rely on a previously published compiler. For a bootstrap checkpoint use `make release-check RELEASE_FULL=1` to run `make rebless-full` in the disposable checkout only.
- Leave the real `refs/` baseline intact. Do not commit, push, create tags or publish releases unless asked. A successful push to `master` handles versioning and publication.

## Development

- Run from the checkout root. `make fixture MATCH=json` runs matching native fixtures. `make dev SUITES="native ycc"` runs selected suites with the current native compiler in every role. Neither checks C-seed parity. See `make help`, `./ytest list` and `test/SUITES.md`.
- Write standalone tools in Y. Use `./ycc run path/to/tool.y -- args` or `./ynew run` for the development compiler. Keep the Make recipe thin; reuse `src/tools/ytest/yt.y` for test subprocesses, timeouts and scratch space. Do not require a preinstalled Y compiler or Python to build, test or package a release.
- `make ynew` checks generations 2 and 3 byte-for-byte. A packed compiler does not see edits to `src/y/std/`, `src/y/arch/` or `src/web/` until rebuilt. Use `--std=source` for local std changes. Compiler builds use `--gc=never`; the default, and the legacy fixture harness, is `--gc=auto`.
- Positive fixtures: `tNNN_name.y` + `.expected`; negative: `eNNN_name.y` with `// expect-error: ...`. File-writing fixtures start with `// scratch` and use relative paths. Keep compiler and library units warning-free.
- After front-end/emitter changes run `./ytest fuzz ITER SEED` with matching compilers. After changing `wasm_lower.y` run `make web-fuzz`. After changing `own.y`, `arch/own.s`, `escape.y` or `lifetime.y` run `./ytest fuzz --own 2000 SEED`.
- Use `make corpus-diff FILES="..."` to review differences before blessing. For performance changes report `make check` and `make bench` results; SCORE 100 ± 2.5 is noise. `make rebless` installs a new reference (see `PORTING.md`). Do not commit build artifacts.
- Runtime/Windows changes: read `docs/TARGETS.md`, use named `os_call` primitives in std, and run `make pe-test pe-cycc` on real Windows, not Wine. `make asm-check` checks assembly with GNU as.

## Y conventions

- For Y work, read [write-y](.agents/skills/write-y/SKILL.md) and only the relevant [references](.agents/skills/write-y/references/). Keep both tracked and usable without compiler sources. When adding or changing language features, builtins, std APIs or tooling, update the affected skill text and references in the same change. Check and run changed examples with the current compiler.
- Prefer short arrows (`x => x + 1`, `(a, b) => a + b`), inferred types and tail expressions. Annotate where needed for inference, forward calls, named receivers or clear contracts. Use `self` for recursion. A trailing `;` discards a block's value. Empty blocks are valid.
- Arrays, records and maps alias. `a + b` allocates and `+=` mutates arrays. Record members preserve identity through union casts and matches. Reuse named types for shared shapes.
- `y_` names are reserved runtime labels. `import std.fs;` bypasses local shadowing. `/** ... */` feeds editor hover. `make fmt-check` checks idempotence; `make fmt` rewrites the tree.

Pass map: `docs/compiler/README.md`. Pack, GC and regions: `docs/compiler/modes.md`. Tests: `test/SUITES.md`. Editor: `src/tools/lsp/LSP.md`. Manual: `docs/src/`.

## Five Standing Rules for `std`

1. **Batteries-included, flat user-facing `std.<mod>`—with internals separated.** Keep imports flat (`std.fs`, `std.http`, `std.audio`, `std.ui`). Keep compiler/runtime internals (`rt`, `str`, `prelude`, `memstat`) and Y-OS kernel modules (`kernel`, `kmem`, `yfs`, `fd`) out of user-facing `std/`.
2. **Methods-first on stateful types; clean constructors & pure transforms.** Every type with state or identity uses receiver methods (`def (f: File) read(...)`). Pure in-memory collections use inherent `new T(...)` constructors; fallible/I/O constructors are plain module-level verbs (`fs.open`, `net.connect`, `img.create`, `audio.create`, `regex.compile`)—never C prefixes (`queue_new`, `dsu_union`, `heap_push`) or mixed `new_X` / `X_new`. Pure stateless transforms stay free functions (`math.gcd`, `path.join`, `json.parse`, `url.parse`, `zlib.deflate`).
3. **Built-in `Result<T, E>` with per-module typed `Error` everywhere failure matters; `T?` only for normal absence.** Delete hand-rolled result wrappers. Every fallible module defines a single `Error` record and returns `Result<T, Error>`. Void-returning fallible operations return `Result<void, Error>`: use `return;` (or fall through) for success and `fail e` for failure.
4. **One `Color` representation: `type Color = long` as `0xAARRGGBB`.** Shared across `img`, `draw`, `ui`, and `tui` (`rgb(r, g, b)` sets `AA = 0xFF`; `rgba(r, g, b, a)` packs `(a << 24) | (r << 16) | (g << 8) | b`; `blend(src, dst)` is source-over compositing; `lerp(a, b, t)` is channel interpolation).
5. **Uniform file hygiene.** Single `export { ... }` block at the top of every user-facing module. Explicit `-> void` on all void functions (no omitted return types, no dummy `-> long` returning `0`). Zero copy-pasted byte/endianness/buffer helpers (`be32`, `le32`, `zeros`, `cstr`); import from `std.struct`.
