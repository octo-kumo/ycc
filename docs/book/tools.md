# Working with ycc

This chapter follows the edit, check and run cycle for a command-line program. Save each example separately. Commands assume `ycc` is on your path.

## Read one line

Save this as `line.y`. Run it locally with `printf 'one\n' | ycc run line.y`.

```y,native
if let some(line) = readline() {
    println("got: ", line)
} else {
    println("end of input")
}
```

```input
one
```

```output
got: one
```

`readline` removes the line feed. Try a blank line and then an empty stream. A blank line gives `some("")`. Only the empty stream prints `end of input`. To read the whole stream, repeat until `none`, not until the first empty line.

## Pass arguments

Save as `words.y` and run `ycc run words.y -- one "two words"`.

```y,runnable
let words = argv()
for word in words[1:] { println(word) }
```

Argument zero names the program; it is not your first input. The shell passes the quoted phrase as one argument. The `--` separates compiler options from program arguments, including ones starting with a dash. For named options see [std.args](std-args.md).

## Choose an exit status

Save as `greet.y`. After running the executable, inspect `$?` in a POSIX shell. With a name the program succeeds; with none it reports a usage error.

```y,check
def main(args: [str]) -> long {
    if args.length != 2 {
        eprintln("usage: greet NAME")
        return 2
    }
    println("hello ", args[1])
    0
}
exit(main(argv()))
```

This `main` is an ordinary function. The final top-level statement calls it. Separating the exit like this lets pending deferred actions in `main` run first.

## Read a diagnostic

```sh
ycc check greet.y
ycc check -W greet.y
ycc check --diagnostics=json greet.y
```

An error blocks the build. A warning calls attention to legal code. Start with the first error in the file, read the reported source location and compare the expected and actual types. Fix that and check again; later errors may be consequences.

`-W` requests more warnings. `--warnings=heap` focuses attention on heap use; `--warnings=all` expands the set. For tooling, JSON diagnostics are one object per line on standard error. Avoid parsing the human-readable text. Next, [repair a few small programs](diagnostics.md) and learn to distinguish a warning from an error.

## Format without surprises

```sh
ycc fmt --check greet.y
ycc fmt greet.y
ycc fmt --check greet.y
```

The first command reports differences without modifying files. The second rewrites the file. A directory argument walks recursively, so review the selection before formatting. Use `ycc fmt -` as a filter. Source with lexical errors or meta blocks may not be formattable.

## Use an editor

On Linux the language server speaks over standard input and output. A client launches `ycc lsp --stdio`; it is not an interactive prompt. Use `--root DIR` for a particular workspace. For the VS Code extension, install `y-lang.vsix` and set `y.lsp.serverPath` if the executable is outside the editor's path.

```y,runnable
/** Convert a count of pairs to individual items. */
def items(pairs: long) { pairs * 2 }
println(items(4))
```

```output
8
```

Hover over `items` to see the documentation. A `//` comment ends at a newline. An ordinary `/* ... */` comment can span lines. Only the documentation form `/** ... */` supplies hover text.

Try Go to Definition on the call and Find References on the declaration. Preview renames across imports before accepting. Inlay hints can show inferred parameter and return types and effect promises. The server reads nearby manifest settings. If its diagnostics disagree with a terminal run, compare the compiler path, manifest, defines, GC mode and source-versus-packed library choice.

## Inspect a build

```sh
ycc -g greet.y -o greet
ycc --time greet.y -o greet
ycc --optimize=size greet.y -o small
```

`-g` includes symbols, debug information and section headers. `--time` reports compiler phase timing and heap use on standard error, not how fast the resulting program runs. Size mode chooses size-oriented target rewrites. Speed is the default.

For a native release, `--strip-assert-source` omits generated file names, locations and condition excerpts from assertion diagnostics. Checks still run and report `assertion failed`, any explicit message and a nonzero exit status. This is a link option, not a way to scrub strings from an existing binary or from debug information. It does not combine with `--ob`.

`--pack` produces a self-decompressing executable on Linux and Windows x64. Linux runs the image from memory. Windows starts a temporary copy as a child, so files beside the launcher are not beside the running image. Compare both disk size and start time before choosing it. This has nothing to do with the library pack carried by `ycc` itself.

## Measure an interval

```y,runnable
let start = clock_us()
let total = [3, 5, 8].reduce((a, b) => a + b, 0)
let elapsed = clock_us() - start
println(total, " in ", elapsed, " us")
```

Use the monotonic clock for differences, and `time_us()` for an epoch timestamp. A short interval can read zero. Measure many turns and keep output outside the timed work. `sleep` takes milliseconds rather than microseconds.

## Keep versions straight

Use `ycc -V` when recording a bug. Include the smallest source, command, target and actual output. `ycc upgrade --check` checks for a release; `ycc upgrade` replaces a release executable. For a source checkout use its build targets instead. In particular, a packed compiler does not acquire a changed standard library simply because you edited a file next to it.
