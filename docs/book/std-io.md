# std.io — Move bytes through streams

A file, socket and in-memory adapter can present the same interface. A `Reader` supplies a read callback. A `Writer` supplies a write callback. Neither interface decides who closes the underlying resource.

## Prepare a buffer

```y,runnable
import std.io;
let buf = io.buffer(8)
println(io.valid_range(buf, 6, 2))
println(io.valid_range(buf, 6, 3))
```

```output
true
false
```

The second number is the starting offset; the third is a count. Starting at six leaves two slots, not three. Allocate once outside a transfer loop. Only the transferred prefix of each read contains fresh data.

## Give an error a name

```y,runnable
import std.io;
def check_count(n: long) -> Result<void, io.Error> {
    if n < 0 { fail io.error("count", io.INVALID) }
}
if let { error: e } = check_count(-1) {
    println(e.operation)
    println(e.code == io.INVALID)
}
```

```output
count
true
```

Use this form when an adapter can reject a request **before** starting I/O. `operation` says what was attempted. `code` lets the caller recognize the reason without comparing prose. Change the argument to zero: a count of zero is valid, so this program prints nothing.

## Write all the bytes

```y,runnable
import std.io;
import std.fs;
let out: io.Writer = fs.stdout()
if let { error: e } = out.write_all(b"hello\n") {
    eprintln(e.operation, ": ", e.code)
}
```

```output
hello
```

A single low-level write may accept only part of a buffer. `write_all` keeps advancing until the data is sent or an error occurs. It does not add a newline of its own. The writer here borrows the process's standard output.

## Simulate a short write

You can test stream handling without a file. The following writer accepts at most one byte on each call and records the positions it was asked to write.

```y,runnable
import std.io;
let offsets: [long] = []
let out: io.Writer = {
    write: (buf, offset, count) => {
        offsets += offset
        min(count, 1)
    }
}
if let { value: n } = out.write_all(b"abc") {
    println(offsets)
    println(n)
}
```

```output
[0, 1, 2]
3
```

The same buffer was presented three times. Each time the offset advanced by one. In a real writer the callback would inspect `buf`, send a prefix starting at `offset`, and return the number sent. A negative return would be a failure. A second attempt to send the **entire** message could duplicate an already written prefix.

## Detect a stalled writer

```y,runnable
import std.io;
let stuck: io.Writer = { write: (buf, offset, count) => 0 }
if let { error: e } = stuck.write_all(b"x") {
    println(e.code == io.NO_PROGRESS)
}
```

```output
true
```

A nonempty write that returns zero did not finish the request. Retrying indefinitely would never make progress. The adapter reports an error instead. Do not apply the same interpretation to a **read** of zero bytes from a nonempty request: that signals end of input.

## Read from memory one byte at a time

A reader fills a buffer supplied by the caller. To see what happens at the byte limit, let our reader hand over exactly one byte per call. The three input bytes spell `tea`.

```y,runnable
import std.io;
let source = b"tea"
let pos = 0
let input: io.Reader = {
    read: (buf, offset, count) => {
        if count == 0 || pos == source.length { return 0 }
        buf[offset] = source[pos]
        pos++
        1
    }
}
match input.read_all(3) {
    { value: bytes } => println(from_bytes(bytes)),
    { error: e } => println(e.code == io.LIMIT)
}
println(pos)
```

```output
tea
3
```

`pos` is a position in the source. `offset` is a position in the destination buffer. They need not be the same. On the fourth call the reader has reached the end and returns zero. The library can now report success: all three bytes fit.

Change only the limit to `read_all(2)`. You should get `true` and **still see 3**. To tell an exact fit from an overlong input the library has to ask for one more byte. It has consumed the `a`, even though the operation failed. Use `read_exact` instead when the next byte must stay available for a following record.

## Distinguish a short record from success

Run locally with `printf abc | ycc run header.y`. Then try just two bytes.

```y,native
import std.io;
import std.fs;
let input: io.Reader = fs.stdin()
match input.read_exact(3) {
    { value: data } => println(from_bytes(data)),
    { error: e } => println(e.code == io.TRUNCATED)
}
```

```input
abc
```

```output
abc
```

The sample input line has a final newline. The first three bytes are `a`, `b` and `c`. The newline is still unread. To test a short record from the shell use `printf ab` without a newline.

An exact read can collect several short reads. It must not pretend a partial record is complete. For variable-length input, `read_all(limit)` reads to EOF and reports `io.LIMIT` if the cap would be exceeded.

## Copy until the end

```y,native
import std.io;
import std.fs;
match io.copy(fs.stdout(), fs.stdin()) {
    { value: n } => eprintln("copied ", n, " bytes"),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```input
blue
green
```

```output
blue
green
```

The destination comes first. Try piping a small text file into the program. The count goes to standard error so redirected standard output contains only the original bytes. Both ends remain open.

For custom loops, a negative transfer count indicates an error. Zero on a nonempty read means EOF. A positive count can be less than requested. Advance by the actual count and guard against a writer that makes no progress.

## See what a caller does with a limit

[The configuration reader](../../examples/toolkit-cli/read_config.y) treats `io.LIMIT` separately from other file errors. Find the bound supplied at the read and follow the error to the user-facing diagnostic. Would it make sense to parse the truncated prefix as if it were the entire configuration?
