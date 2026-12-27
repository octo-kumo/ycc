# Getting Started

You can write a complete Y program in one line. Save the next line as `hello.y`, or use Run in the web edition. There is no special `main` function to find: the program starts at the top of the file.

## Say hello

```y,runnable
println("hello, world")
```

```output
hello, world
```

The quotation marks delimit the text. They are not part of the output. The parentheses tell Y to call `println` with that text. After writing it, `println` starts a new line.

Change the greeting and run it again. If you leave off the closing quote, the compiler cannot tell where the text ends. Put the quote back before continuing.

## Get a compiler

If you have the packed `ycc` executable for your system, put it on your search path. Check the version before starting. The compiler carries the standard library; you do not have to install each module.

```sh
ycc --version
ycc --help
```

To build instead, start in the repository root on Linux with GNU Make, GCC and the Boehm collector (`libgc.so.1`). The first build uses the checked-in C seed. Later in the book we will see how Y compiles itself.

```sh
make ycc
./ycc --version
```

The examples below use `ycc`. If you are using the checkout, substitute `./ycc` when in the repository root, or the absolute path to that file from elsewhere.

## Check before running

```sh
ycc check hello.y
```

A successful check need not print anything. It reads the program and checks it without executing the print call. To see a diagnostic, temporarily change `println` to `printlnn`. Read the first reported position and the name the compiler could not resolve. Undo the edit. For a guided look at this error and others, see [Read and Repair a Diagnostic](diagnostics.md).

## Run once

```console
$ ycc run hello.y
hello, world
```

Here `$` is the shell prompt. Type only what follows it. The second line is your program's output.

## Keep the executable

```sh
ycc hello.y -o hello
./hello
```

The first command writes an executable. Only the second runs it. Change the source and run `./hello` again: you still have the old greeting until you compile again. Use `run` for short experiments and `-o` when somebody else will run the result.

## Control line breaks

```y,runnable
print("one")
print("two")
println()
println("three")
```

```output
onetwo
three
```

The first line is `onetwo`, with no space. The empty call ends that line. The next call writes `three` on its own line.

## Separate the pieces yourself

```y,runnable
println("room", " ", 7)
```

```output
room 7
```

The arguments are written in order. The space comes from the middle argument, not from the commas. Use `eprint` and `eprintln` for diagnostics on the separate standard error stream. That leaves standard output available for another program to consume.

## Follow a path through the book

- New to Y? Start with [values](02-values-and-types.md). Each runnable block is a fresh program. Predict its output before running it.
- Building a project? Visit [modules and packages](08-modules-and-packages.md) and the [standard library directory](12-targets-and-stdlib.md).
- Looking for practice? Print [ticket totals](practice-tickets.md), build a [reading list](practice-reading-list.md), then validate a [score sheet](practice-scores.md). Each exercise starts with fixed input and includes a worked solution.
- Curious about implementation? Take the [compiler walkthrough](compiler-front-end.md) with a working checkout. Use the Language Reference for the full grammar and operator tables.

Some examples need a terminal, a second file or a device. Their introductions describe how to run them locally. You do not need those facilities to work through the basics.
