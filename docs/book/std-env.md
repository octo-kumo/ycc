# std.env — Read the process environment

Environment variables are process inputs, not constants baked into a binary. Their presence and values differ between a shell, an editor, a test runner and a web host.

## Supply a local default

```y,runnable
import std.env;
let format = env.get("Y_REPORT_FORMAT") ?? "plain"
println(format)
```

Normally this prints `plain`. Save the program and try `Y_REPORT_FORMAT=short ycc run report.y` in a POSIX shell. A defined but empty value is not missing; handle that separately if it is invalid.

## Tell missing from empty

```y,runnable
import std.env;
match env.get("Y_REPORT_TITLE") {
    none => println("use the default title"),
    some("") => println("hide the title"),
    some(title) => println(title)
}
```

Run once without defining the variable. Then run `Y_REPORT_TITLE= ycc run report.y`. The second case is useful for an intentional override. A plain `??` default would deal only with the first case.

## Ask for the working directory

```y,native
import std.env;
match env.cwd() {
    { value: dir } => println(dir),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

The current directory belongs to the running process. It need not contain the source or executable. A lookup can fail, so `cwd` returns a result rather than an optional string.

## Check a directory change

```y,native
import std.env;
if let some(err) = env.chdir(".") {
    eprintln(err.operation, ": ", err.code)
} else {
    println("directory selected")
}
```

```output
directory selected
```

The dot means “the current directory”, so this exercises the operation without moving away from the original location. In a short command-line tool you might select a project directory once at startup. An error leaves you unable to assume that subsequent relative names refer to the project.

## Prefer explicit paths

`env.chdir` changes how subsequent relative paths are interpreted throughout the process. Check its optional error before assuming it succeeded. Library code should generally take a directory argument and use [std.path](std-path.md) instead.

`env.entries()` gives the environment as strings. Treat it as private input; read just the names you need rather than printing everything in diagnostics. A compile-time generator uses [explicit build inputs](11-metaprogramming-and-compiler.md) instead.

## Count settings without printing their values

```y,native
import std.env;
let settings = env.entries().filter(s => s.starts_with("Y_REPORT_"))
println(settings.length)
```

Save this as `count.y`. In a shell with no other `Y_REPORT_` settings, run:

```sh
Y_REPORT_TITLE= Y_REPORT_FORMAT=plain ycc run count.y
```

The count is two. Each environment entry has the form `NAME=value`, so even the empty title contributes one entry. Matching a prefix is useful for a count. To fetch exactly one value use `get`, not a prefix search that could also select longer names.

## Compare two uses of the environment

In [the toolkit tests](../../examples/toolkit-cli/selftest.y), find the call to `env.cwd` that turns a relative path into an absolute one. Then compare the lookup of a named setting in [the X11 client](../../examples/x11/xwire.y). Why is absence normal for the second operation but not a useful working directory for the first?
