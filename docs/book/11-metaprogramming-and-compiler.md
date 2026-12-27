# Compile-Time Generation

Ordinary functions run in your program. A meta block runs while the compiler builds the program. Its result becomes **source code**. Start by inspecting that source rather than debugging the final executable.

## Substitute an expression

Save as `generated.y`. Use the local compiler for generation.

```y,native
const SIZE = #{ 2 * 3 }#;
#{ "println(SIZE)" }#
```

```output
6
```

```sh
ycc --emit=source generated.y
ycc run generated.y
```

You should see a declaration initialized with 6 and a call to `println`. The calculation happened during generation. The call in the generated source runs in the final program. The block must yield something renderable; an action returning `void` is not source.

## Quote text as a literal

```y,native
const TITLE = #{ ycc_quote("Good morning") }#;
#{ "println(TITLE)" }#
```

```output
Good morning
```

A string returned by a block goes directly into the source. Without `ycc_quote` the two words would land as bare tokens. With it the generated initializer is a string literal, including its quotation marks.

## Supply a build input

Save this as `mode.y`.

```y,native
const MODE = #{ ycc_quote(ycc_define("MODE") ?? "dev") }#;
#{ "println(MODE)" }#
```

```sh
ycc run mode.y
ycc run -D MODE=release mode.y
ycc run -D MODE=release -U MODE mode.y
```

The outputs are `dev`, `release` and `dev`. A bare `-D NAME` means `1`. Later options override earlier ones and manifest defaults in `[defines]`. Use named inputs rather than the host environment. A changed define affects package caching.

`ycc_defined` tests presence and `ycc_flag` interprets a flag value. The generator's `YCC` record distinguishes the host from the requested target. This matters when a Linux compiler is building a Windows program.

## Distinguish a switch from its presence

Save as `switch.y`. The first constant asks whether a definition exists. The second asks what the definition means as a switch.

```y,native
const SUPPLIED = #{ ycc_defined("TRACE") }#;
const ENABLED = #{ ycc_flag("TRACE") }#;
#{ "println(SUPPLIED, \" \", ENABLED)" }#
```

```output
false false
```

With no definition the two questions agree. Give them a reason to disagree:

```console
$ ycc run -D TRACE=0 switch.y
true false
$ ycc run -D TRACE switch.y
true true
```

An empty value, `0`, `false`, `no` and `off` count as off for `ycc_flag`. Use `ycc_define` when your program has its own allowed spellings.

## See a target before it runs

Save as `build-info.y`. In the generator, `ycc_consts()` returns source for three constant declarations. The second block puts a use of those names into the finished program.

```y,native
#{ ycc_consts() }#
#{ "println(YCC_TARGET, \" \", YCC_OS, \" \", YCC_ARCH)" }#
```

Inspect the source for a different [target](targets.md) without launching its executable:

```sh
ycc --target=win --emit=source build-info.y
ycc --target=web --emit=source build-info.y
```

Look at the initializers. For Windows they are `"win"`, `"windows"` and `"x64"`. For the web they are `"web"`, `"web"` and `"wasm32"`. The compiler still runs on the same host. These constants describe **the output**.

## Match one of several targets

```y,native
const HOSTED = #{ ycc_target_is("linux,windows") }#;
#{ "println(HOSTED)" }#
```

Each comma-separated name is compared with the target, OS and architecture. The test is an **alternative**, not a conjunction. For example, `"linux,aarch64"` also matches an x64 Linux build because its target matches the first name. To require both use `YCC.os == "linux" && YCC.arch == "aarch64"` inside a block.

## Write code as a quote

```y,native
let field = "total"
let source = ${ println(#{field}#) }$
println(source)
```

A quote produces a string. It does not execute the print call inside it. Inserting `field` here produces the identifier `total`. The outer print shows the generated text. Inside a quoted string literal, an insert is escaped for that literal instead.

## Generate a declaration

```y,native
def getter(name: str) -> str {
    ${ def get_#{name}#() -> str { "#{name}#" } }$
}
#{ getter("city") }#
#{ ${ println(get_city()) }$ }#
```

```output
city
```

The same text is used in two positions. The name fragment forms `get_city`; the string literal holds `"city"`. Inspect with `--emit=source` and check the resulting declaration as if it were handwritten. For generating code from a type's fields, continue with [std.reflect](std-reflect.md).

## Keep the two runs apart

- Place blocks at the top level, not inside a function or type body. The generator is itself a program made from the file. Ordinary top-level effects can run during generation as well as in the result. Prefer declarations and put effects in the emitted code.
- Nested blocks expand from the inside out, with at most eight levels. Generated text is not scanned for another round of new meta blocks.
- A diagnostic in emitted text points back to the block's line. Inspect the expanded source first. If ordinary syntax is wrong, reduce the generator to the smallest text that demonstrates it.
- Use `--no-meta` to refuse generators. Checking source with meta enabled is not a promise never to run code during the build.

## Inspect the next stage

`--emit=source` stops after expansion. `--dump=tokens` shows what the lexer reads next. The [compiler walkthrough](compiler-front-end.md) follows a single program through those stages, the checked tree, storage analysis, machine instructions and linking.
