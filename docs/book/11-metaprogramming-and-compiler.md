# Metaprogramming & Compiler Stages

`ycc` supports compile-time code generation and exposes every pass of its pipeline as plain text.

## Compile-time meta blocks

Code inside `#{ ... }#` runs at compile time and emits Y source into the surrounding file. Pass build inputs with `-D NAME=VALUE`, and inspect the generated source with `--emit=source`:

```console
$ ./ycc -D MODE=fast --emit=source app.y
```

Compile-time generators receive no host environment variables so builds remain reproducible. Pass `--no-meta` to forbid meta blocks.

## Inspecting compiler stages

You can dump any phase of compilation without a debugger:

| Flag | What it prints |
|---|---|
| `--dump=tokens` | Lexical tokens with line and column |
| `--dump=ast` | Parsed syntax tree |
| `--dump=renamed` | Tree with unique binding names |
| `--dump=types` | Inferred and checked types |
| `--dump=owned` | Explicit copies and frees |
| `--dump=lifetime` | Allocations and reclaiming regions |
| `--dump=ir` / `ir-opt` | Intermediate representation before/after optimization |
| `--emit=asm` / `wat` | Target assembly or WebAssembly text |

Try running this listing and switching between the Output, Tokens, AST, Types, and Lifetimes tabs:

```y,runnable
let base = [10, 20];
let next = base + [30];
println("base:", base, "next:", next);
```
