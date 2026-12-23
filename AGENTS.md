# Y compiler

Maintain `src/y/` in Y. `bootstrap/ycc.c` and `bootstrap/sources.json` are generated; `src/c/` is the host runtime. Never discard `refs/` or replace the blessed comparison compiler (`refs/ycc.ref`) as a side effect of development.

## Development

- `make fixture MATCH=json` builds the native compiler and runs matching `test/y/native` fixtures. `make dev SUITES="native ycc"` runs selected suites using current sources; `make help` and `./ytest list` list alternatives. Neither checks parity with the C seed.
- `make ynew` checks generations 2 and 3 byte-for-byte. A packed compiler does not see edits to `src/y/std/`, `src/y/arch/` or `src/web/` until rebuilt. Use `--std=source` for local std changes. Compiler builds use `--gc=never`; the default, and the legacy fixture harness, is `--gc=auto`.
- Positive fixtures: `tNNN_name.y` + `.expected`; negative: `eNNN_name.y` with `// expect-error: ...`. File-writing fixtures start with `// scratch` and use relative paths. Keep compiler and library units warning-free. After front-end/emitter changes run `./ytest fuzz ITER SEED` with matching compilers. After changing `wasm_lower.y` run `tools/web-fuzz.py`. After changing `own.y`, `arch/own.s`, `escape.y` or `lifetime.y` run `./ytest fuzz --own 2000 SEED`.
- Use `make corpus-diff FILES="..."` to review differences before blessing. For performance changes report `make check` and `make bench` results; SCORE 100 ± 2.5 is noise. `make rebless` installs a new reference. At bootstrap checkpoints use `make bootstrap-update` then `make rebless-full` (see `PORTING.md`). Do not commit build artifacts.
- Runtime/Windows changes: read `docs/TARGETS.md`, use named `os_call` primitives in std, and run `make pe-test pe-cycc` on real Windows, not Wine. `make asm-check` checks assembly with GNU as.

## Y conventions

- For Y work, read [write-y](.agents/skills/write-y/SKILL.md) and only the relevant [references](.agents/skills/write-y/references/). Keep both tracked and usable without compiler sources. When adding or changing language features, builtins, std APIs or tooling, update the affected skill text and references in the same change. Check and run changed examples with the current compiler.
- Prefer short arrows (`x => x + 1`, `(a, b) => a + b`), inferred types and tail expressions. Annotate where needed for inference, forward calls, named receivers or clear contracts. Use `self` for recursion. A trailing `;` discards a block's value. Empty blocks are valid.
- Arrays, records and maps alias. `a + b` allocates and `+=` mutates arrays. Record members preserve identity through union casts and matches. Reuse named types for shared shapes.
- `y_` names are reserved runtime labels. `import std.fs;` bypasses local shadowing. `/** ... */` feeds editor hover. `make fmt-check` checks idempotence; `make fmt` rewrites the tree.

Pass map: `docs/compiler/README.md`. Pack, GC and regions: `docs/compiler/modes.md`. Tests: `test/SUITES.md`. Editor: `src/tools/lsp/LSP.md`. Manual: `docs/src/`.
