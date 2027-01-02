# Y Language Support

Open a `.y` file to start `ycc lsp`. The extension provides syntax highlighting,
diagnostics, formatting, the document outline, hover, completions, go-to-definition,
signature help, workspace symbol search, references, rename, semantic
highlighting, inlay hints and code actions.

## Install

1. Download `y-lang.vsix` and the compiler for your machine from the same GitHub release.
2. Put the executable on your PATH as `ycc` or set `y.lsp.serverPath` to its absolute path.
   On Linux, make the binary executable with `chmod +x ycc`.
3. Run **Extensions: Install from VSIX...** in VS Code and choose the downloaded file.
   The terminal equivalent is `code --install-extension y-lang.vsix`.

The server currently uses Linux process isolation. Use a Linux extension host,
including a remote Linux workspace or WSL. Install the compiler on that host.
The VSIX contains the bundled language client and grammar. The compiler supplies the server,
formatter and standard library.

If you previously set the path to `yserve`, change it to the compiler executable.
Leave off the `lsp` argument. The extension adds it automatically.

## Project settings

Diagnostics use the nearest `y.toml`. Save changes to refresh open files.
For example, in a project with sources under `src`, add these settings to
the existing package table to allow automatic GC selection.

```toml
[package]
name = "demo"
src = ["src"]
gc = "auto"
```

The server also reads package `harden` and the `[defines]` table. Standalone
commands like `ycc check app.y` still need the corresponding command-line flags.

## While editing

Type `ra` or `rea` for completions with signatures and descriptions for
`range` and `readline`. Interpolated strings highlight expressions inside
braces, including multi-line strings.

- **Format Document** and **Y: Format Document** use the same formatter as
  `ycc fmt`. Buffers with lexical errors or meta blocks are left unchanged.
- Use **Go to Symbol in Workspace** to find top-level declarations, including
  unopened files. **Go to Definition**, **Find All References** and **Rename
  Symbol** use unsaved buffers. References and rename also check workspace
  callers that import the declaring file.
- Use **Rename Symbol** on a variable, parameter, function or receiver method.
  Review the proposed changes for declarations, calls, named arguments and
  exports. Builtins, record fields and type aliases are outside rename support.
  Unopened callers that require generated code can limit the search.
- **Quick Fix** can discard an unused local while keeping its initializer or
  remove an unused import. **Refactor** can add an inferred type annotation.
- The editor can show inferred types and parameter names at literal arguments.
  Use VS Code's `editor.inlayHints.enabled` and `editor.semanticHighlighting.enabled`
  settings to control hints and semantic colors. The TextMate grammar works
  while the server starts.
- Type `(` or `,` in a call for parameter help. Use **Go to Symbol in Editor**
  for the document outline.
- **Y: Show Server Output** opens the server log. After changing settings, run
  **Y: Restart Language Server**.

## Settings

| Setting | Default | Effect |
|---|---|---|
| `y.lsp.serverPath` | empty | Explicit compiler path. Otherwise search beside the extension, the trusted workspace root, then PATH. |
| `y.lsp.rootPath` | first workspace folder | Sets the search root. File imports resolve from the importing file. |
| `y.lsp.checkOnChange` | true | Check edits as they arrive. Disable for checks on open and save only. Navigation still uses edits. |
| `y.lsp.warnings` | false | Request extra compiler warnings with `-W`. |
| `y.lsp.trace.server` | off | Log protocol traffic with `messages` or `verbose`. |
| `y.lsp.timing` | true | Report slow requests in the Y output channel. |

## Build from source

From the repository root run `make ycc lsp-vsix lsp-e2e`. The VSIX is created
in `src/tools/lsp/vscode-y-lang/`. The extension needs Bun to build: `make lsp-ext`
installs the locked dependencies and bundles the extension, and `make lsp-vsix`
packages that bundle with `--no-dependencies`. Use `make lsp-grammar`
to regenerate the syntax grammar from the compiler schema.
