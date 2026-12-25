# Getting Started

This book introduces Y from the basics: values, control flow, arrays, records, functions, error handling, checked lifetimes, and targets.

## What Y is

Y is a small, statically checked systems language. Its compiler, `ycc`, is written in Y and compiles directly to static Linux (x86-64 and AArch64) ELF executables, Windows PE32+ binaries (`--target=win`), freestanding kernel images (`--target=kernel`), or WebAssembly modules (`--target=web`) without a C compiler, assembler, or linker.

## Building ycc locally

On Linux x86-64 with GCC and `libgc.so.1` installed, build the compiler from the repository root:

```console
$ make          # GCC builds ./cycc from bootstrap/ycc.c
$ make ycc      # cycc builds ./ycc and verifies byte-identical self-compile
```

A built `ycc` binary carries the standard library and runtime precompiled inside itself, so it can be copied anywhere.

## First program

Top-level statements run directly, with no `main` function required. Edit the example below and click Run:

```y,runnable
println("hello, world");
let year = 2026;
println("ycc", year);
```

From a terminal, `./ycc run hello.y` compiles and executes the file in one step. Pass `-o hello` to write a standalone executable:

```console
$ ./ycc hello.y -o hello && ./hello
hello, world
```

## Projects with y.toml

Multi-file projects use a `y.toml` manifest. Running `ycc build` caches compiled objects and dependencies, and `ycc build --target=web` produces a deployable web site:

```toml
[package]
name = "app"
lib = "src/lib.y"

[bin]
app = "src/main.y"

[dependencies]
json = { path = "../json" }
```
