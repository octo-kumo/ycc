# std.process — Run a child process

Running an external executable involves two separate outcomes. The system can fail to start or wait for it. Or the program can run successfully as a process but report an unsuccessful operation. These examples assume a local Linux machine with the indicated commands.

## Inspect the exit status

```y,native
import std.process;
let cmd = process.command("/bin/false", [])
match cmd.run() {
    { value: status } => println("exit ", status.code),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
exit 1
```

A normal nonzero exit still has a `Status`. The example prints `exit 1`. Inspect `signal` when termination was not a normal exit. If the only question is whether the exit was successful, use `process.succeeded(cmd.run())`.

## Ask one yes-or-no question

```y,native
import std.process;
let cmd = process.command("/bin/false", [])
println(process.succeeded(cmd.run()))
```

```output
false
```

Compare this with `exit 1` above. The Boolean is convenient when the caller only needs to decide whether to continue. It discards the distinction between an unsuccessful exit and an error starting or waiting for the program.

## Pass arguments without a shell

```y,native
import std.process;
let cmd = process.command("/bin/echo", ["two words", "*.y"])
match cmd.capture(b"", 1024) {
    { value: out } => print(from_bytes(out.stdout)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
two words *.y
```

Each array item is one argument. The star stays a star. Choose `process.shell` only for a fixed trusted script when you actually want shell syntax. Do not build shell text by concatenating user input.

## Request shell syntax deliberately

```y,native
import std.process;
let cmd = process.shell("printf one && printf two")
match cmd.capture(b"", 64) {
    { value: out } => println(from_bytes(out.stdout)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
onetwo
```

Here `&&` belongs to the shell. It runs the second command only when the first succeeds. Neither `printf` inserts a newline; the Y call to `println` does that. Passing `"&&"` as an argument to `process.command` would not arrange two commands.

## Send input and collect output

```y,native
import std.process;
let cmd = process.command("/bin/cat", [])
match cmd.capture(b"first\nsecond\n", 4096) {
    { value: out } => println(out.stdout.length, " bytes"),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
13 bytes
```

The output has 13 bytes. `capture` supplies the input and collects stdout and stderr separately. Check `out.status` before treating the data as a successful result. The output limit bounds collection; an error can carry a status if one was obtained.

For more control, `start` returns a child with streams. Use `communicate` to complete a bounded exchange. In a custom exchange, `child.close_input()` tells the child there will be no more bytes. Drain both output streams: either pipe can fill while a parent waits. Finish and reap the child rather than dropping its handle.

## Finish a started child

```y,native
import std.process;
let command = process.command("/bin/cat", [])
match command.start() {
    { error: e } => eprintln(e.operation, ": ", e.code),
    { value: child } => {
        match child.communicate(b"hello\n", 1024) {
            { value: out } => println(out.status.code),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
    }
}
```

```output
0
```

Unlike `capture` this gives you the `Child` before beginning the exchange. The first failure path concerns launching the child. The second concerns communicating with it and collecting its status. After a successful exchange, `out` is a `process.Output`, not the child itself. Do not start a second conversation on the same pipes.

## Signal the end of an empty input

A program that reads to EOF can wait forever if its parent simply waits for it to finish. This particular child is `cat` with **no input at all**. There is no output to drain. Close the writing end first.

```y,native
import std.process;
import std.io;
def finish() -> Result<long, io.Error> {
    let child = try process.command("/bin/cat", []).start()
    defer child.close()
    try child.close_input()
    let status = try child.close()
    { value: status.code }
}
match finish() {
    { value: code } => println(code),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
0
```

The explicit `close` closes the remaining streams and waits for the child. The deferred call covers a failed `close_input`. After a successful wait another `close` returns the saved status. This is not a way to **capture** a command's output: closing the pipes discards anything unread. Use `communicate` for the general case.

## Test the caller from another process

In [the editor checks](../../examples/editor/check.y), find `process.command(SELF,`. The tests pass a sequence of keys and fixed screen dimensions to a fresh copy of the program. Compare the captured output and the child status. Why might checking only the status miss a drawing error?
