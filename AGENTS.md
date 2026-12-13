# Y compiler

Maintain `src/y/` in Y. `bootstrap/ycc.c` and `bootstrap/sources.json` are generated; `src/c/` is the host runtime. Never discard `refs/` or replace the blessed comparison compiler (`refs/ycc.ref`) as a side effect of development.

## Development

- `make fixture MATCH=json` builds the native compiler and runs matching `test/y/native` fixtures. `make dev SUITES="native ycc"` runs selected suites using current sources; `make help` and `./ytest list` list alternatives. Neither checks parity with the C seed.
- `make ynew` checks generations 2 and 3 byte-for-byte. A packed compiler does not see edits to `src/y/std/`, `src/y/arch/` or `src/web/` until rebuilt. Use `--std=source` for local std changes. Compiler builds use `--gc=never`; the legacy fixture harness opts into `--gc=auto`.
- Positive fixtures: `tNNN_name.y` + `.expected`; negative: `eNNN_name.y` with `// expect-error: ...`. File-writing fixtures start with `// scratch` and use relative paths. Keep compiler and library units warning-free. After front-end/emitter changes run `./ytest fuzz ITER SEED` with matching compilers.
- Use `make corpus-diff FILES="..."` to review differences before blessing. For performance changes report `make check` and `make bench` results; SCORE 100 ± 2.5 is noise. `make rebless` installs a new reference. At bootstrap checkpoints use `make bootstrap-update` then `make rebless-full` (see `PORTING.md`). Do not commit build artifacts.
- Runtime/Windows changes: read `docs/TARGETS.md`, use named `os_call` primitives in std, and run `make pe-test pe-cycc` on real Windows, not Wine. `make asm-check` checks assembly with GNU as.

## Y conventions

- `self` for recursion. A trailing `;` discards a block's value; empty blocks are valid. Annotate parameters without defaults, forward returns, and ambiguous `[]`/`none`.
- Arrays, records and maps alias. `a + b` allocates; `+=` mutates arrays. Union casts may copy: don't write through them expecting to change the union. Reuse named types for shared shapes.
- `y_` names are reserved runtime labels. `import std.fs;` bypasses local shadowing. `/** ... */` feeds editor hover. `make fmt-check` checks idempotence; `make fmt` rewrites the tree.

Pass map: `docs/compiler/README.md`. Pack, GC and regions: `docs/compiler/modes.md`. Tests: `test/SUITES.md`. Editor: `src/tools/lsp/LSP.md`. Manual: `docs/src/`.
