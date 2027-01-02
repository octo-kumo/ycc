# Y editor support

The compiler provides `ycc lsp` over stdio and `ycc fmt` for files, directories
and stdin. See the [VS Code guide](vscode-y-lang/README.md) for installation,
commands and settings. GitHub releases include the VSIX and its checksum.

## Current implementation

- `src/y/ycc.y` selects a command and loads the bundled std pack.
  `src/y/format.y` and the server both call `src/y/lsp/fmt.y`.
- `src/y/lsp/server.y` owns stdio framing and process isolation on Linux.
  The supervisor applies incremental UTF-16 changes in order and keeps the
  latest complete text and version per open URI. A replacement worker starts
  from these snapshots, including unsaved imports. Workers retire after 64
  messages or when reported resident memory exceeds 512 MiB.
- `scan.y` and `diag.y` reuse unchanged token prefixes through the last
  safe semicolon, both in the editor buffer and in the compiler's spliced
  program. The worker keeps per-file scope and workspace indexes across
  unrelated edits. The compiler's expression and receiver tables belong to
  one active document. Edits that preserve code tokens and their coordinates
  can reuse those tables. Switching compilation units or changing code in
  the unit still requires a fresh parse and type check.
- The diagnostic child reads the nearest `y.toml` for package source roots,
  GC mode, hardening and build defines. It uses the compiler manifest parser
  without fetching dependencies. A watched manifest change invalidates the
  cached project settings and refreshes open documents.
- Builtin completion, signature help and hover share `builtin_help.y`.
  Semantic tokens classify expressions inside interpolated strings.
- `diag.y` uses the check-only path in `native.emit_program`, including
  escape and lifetime analysis. The editor requests lint even on type errors.
  An isolated child returns diagnostics and the resolved dependencies, so
  changing an open import also refreshes its open callers. A nearby
  `.ycontext` can name a shared entry file.
- `workspace.y` lazily indexes top-level declarations and imports in the
  initial workspace folders, falling back to the root URI or server root.
  Search is a case-insensitive substring match. Directory traversal skips
  hidden entries, symlinks, node_modules, target, build and dist. Open buffers
  override disk. The VS Code client watches Y sources and `.ycontext` files.
- `bindings.y` uses compiler binding identities for highlights, references
  and rename. It follows reverse import edges, checking unopened candidate
  callers in isolated children with meta expansion off. A declaration's
  file, line and byte column identify it across programs. Ambiguous or
  unverifiable renames can be refused. The client receives a workspace edit
  and decides whether to apply it.
- `features.y` supplies full and range semantic tokens (including server-driven
  highlighting for keywords, contextual keywords, built-in types, enum members,
  type parameters and numeric literals), inferred type and literal argument
  hints, unused binding and import fixes, and a refactoring to insert an
  inferred type. Because coloring and vocabulary come from `ycc lsp` itself,
  upgrading `ycc` updates editor highlighting and suggestions without requiring
  a VS Code extension upgrade; VS Code keeps TextMate syntax as a fallback.
  `assist.y` handles signature help on incomplete and generic calls.
- `diag.y` keeps `test {}` and named `test name {}` scopes active for checking,
  types, hover, completion, outline and semantic tokens without running tests.
  Module completions read linked unit exports, exported unit types and packed
  generic std templates so upgrading `ycc` brings new std APIs immediately.

## Verification

Use `make dev SUITES=lsp` for unit fixtures and `make lsp-ext lsp-e2e` for
the packed compiler, JSON-RPC client and extension activation tests. The
extension build and client checks need Bun. The release workflow also exercises
the extracted VSIX against the release binary. The activation check uses the
real language client with a stub VS Code host.

`./ytest check-refs` checks compiler symbol references in this file. Cite
symbols rather than line numbers. `./ytest check-names` checks top-level
declarations for collisions: path imports share a namespace.

## Changing the server

- `rpc.y` frames JSON-RPC by byte length. Keep stdout for protocol messages.
  `pos.y` converts zero-based UTF-16 positions to the compiler's byte positions.
  Cover framing, split input and edit sequences in `t023_rpc` and `t022_doccache`.
- `scan.y` uses `lexer.tokenize_lsp`; syntax repair works on a copy. `scope.y`
  indexes declarations as written. Use `types.expr_type` for inferred types
  and the binding identities from `rename.rename_program_x` across files.
  `./ycc run src/tools/lsp/test/request-cost.y` measures cold indexing phases,
  not end-to-end request latency.
- Keep `initialize` capabilities, request handlers and the client's settings
  in sync. Test protocol results as well as the underlying lookup.
- Edit shared vocabulary and string signatures in `src/y/language_schema.y`.
  Run `make lsp-grammar` to update the TextMate grammar, then
  `make lsp-grammar-check` to check it against the compiler.
