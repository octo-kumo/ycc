# std.fs — Open files and directories

Use a one-call helper when a file fits your memory budget. Open a `File` when you need a cursor, repeated reads or a stream borrowed by another component. The error type is [io.Error](std-io.md). For a step-by-step project with directories, in-place edits and cleanup, [keep a local notebook](fs-workspace.md).

The next few steps use one file. Save each program separately and run them in order from the **same fresh directory**. Use an absolute path to your compiler if it is not on your search path.

## Create without replacing

Begin with an empty file. Ask the system to fail if the name is already taken.

```y,native
import std.fs;
match fs.create_new("note.txt") {
    { value: file } => {
        if let { error: e } = file.close() {
            eprintln(e.operation, ": ", e.code)
        } else {
            println("created")
        }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
created
```

The successful branch owns an open file. Even though there is nothing to write yet, the program must close it. Check the close too: opening and closing can fail independently. Run the program a second time. It should report an error instead of replacing `note.txt`. Leave the file in place.

## Append a line

```y,native
import std.fs;
match fs.append_text("note.txt", "hello\n") {
    { value: n } => println("wrote ", n),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
wrote 6
```

The newline is the sixth byte. This helper opens and closes the file for you. A second run would add another six bytes at the end, so run this step **once**. Choose `append` for bytes rather than text. The corresponding `write` and `write_text` operations **truncate** the file first. Do not use them to add to a log.

## Read a bounded text file

```y,native
import std.fs;
match fs.read_text("note.txt", 4096) {
    { value: text } => print(text),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
hello
```

The text already includes the newline, so `print` is enough. The second argument limits bytes, not lines. Use `read` to keep binary data as bytes or `read_lines` when line boundaries matter. A separate `exists` check is no guarantee the file can still be opened.

## Ask for one byte too few

What if we have space for the five letters but not the newline?

```y,native
import std.fs;
import std.io;
match fs.read_text("note.txt", 5) {
    { value: text } => print(text),
    { error: e } => println(e.code == io.LIMIT)
}
```

```output
true
```

The helper reads a **whole file** or returns an error. It does not pretend the first five bytes are the whole input. Change the limit to 6 to see success. To read just a prefix on purpose, open a stream instead.

## Borrow a reader

Keep using the directory that contains the six-byte `note.txt`. The program needs only the first five bytes.

```y,native
import std.fs;
import std.io;
def prefix(name: str) -> Result<[byte], io.Error> {
    let file = try fs.open(name)
    defer file.close()
    file.reader().read_exact(5)
}
match prefix("note.txt") {
    { value: data } => println(from_bytes(data)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
hello
```

The deferred close covers success and failure. A reader or writer borrows the file and is invalid after close. Return bytes from the function, not a reader referring to that closed file.

## Fill part of an existing buffer

Stay in the same directory. Reserve one byte on either side of the data. The first argument to `read_into` is the **whole** buffer. The next two arguments select the part that the file can fill.

```y,native
import std.fs;
match fs.open("note.txt") {
    { value: file } => {
        defer file.close()
        let buf = b"[.....]"
        let n = file.read_into(buf, 1, 5)
        if n < 0 { eprintln("read: ", n) }
        else { println(from_bytes(buf)) }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
[hello]
```

With this small regular file all five bytes arrive at once. Change the count to 2. The result is `[he...]`: the other three bytes retain their old values. A positive count can still be smaller than requested. For a nonempty read, zero means end of input. Use only the `n` newly filled bytes.

`write_from` is the corresponding operation in the other direction. Advance by the number actually transferred, not the number requested. If you need every byte, use a reader's `read_exact` or a writer's `write_all` instead of assuming one call will suffice. `file.read_all(limit)` reads from the current cursor up to end of file, failing if the limit would be exceeded.

## Move through a file

`open` defaults to read mode. `w` truncates, `a` appends and `x` requires a new file. Add `+` to request both directions. For a seekable file, `file.seek(0, fs.START)` goes back to the start. `CURRENT` and `END` measure an offset from the current position or end. Check the returned position.

This local example reuses the six bytes `hello\n` in `note.txt` from above. Seek relative to the end and read just the last two bytes.

```y,native
import std.fs;
import std.io;
def tail() -> Result<[byte], io.Error> {
    let file = try fs.open("note.txt")
    defer file.close()
    try file.seek(-2, fs.END)
    file.reader().read_exact(2)
}
match tail() {
    { value: data } => print(from_bytes(data)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
o
```

The result is the letter `o` and a newline. The seek and the reader use the same cursor. For a non-seekable input such as a pipe, process bytes in order instead.

## List a directory

```y,native
import std.fs;
match fs.list_dir(".") {
    { value: names } => println("note.txt" in names),
    { error: e } => eprintln(e.code)
}
```

```output
true
```

This tests for just our file, not the exact contents of your working directory. Names arrive sorted. Join each name with its parent before using it outside that directory. Use `is_file` or `is_dir` to classify an entry. `make_dirs` can create missing parents. Operations such as `rename` and `remove_file` return an optional error, unlike byte-counting writes. `remove_all` is recursive; use it only on a tree you intend to delete.

## Ask for file size

```y,native
import std.fs;
match fs.size("note.txt") {
    { value: bytes } => println(bytes),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
6
```

With the earlier file the answer is 6, including the newline. This is metadata about a path at the time of the call, not a guarantee of how many bytes you will read later. Use `mode` to inspect mode bits and `set_mode` to request a change on hosts that support it.

## Distinguish capacity from file length

These are test counters, not a query about your computer. Each block holds 1024 bytes. Of 100 blocks, 30 are free but only 25 available to the caller.

```y,runnable
import std.fs;
match fs.space_from_blocks(1024, 100, 30, 25) {
    { value: s } => println(s.total, " ", s.used, " ", s.avail),
    { error: e } => println(e.code)
}
```

```output
102400 71680 25600
```

On a supporting host, call `file.space()` to ask the filesystem for actual counts. The result is a `Space` in bytes. `file.mount_id()` identifies the mount on Linux. Both calls borrow the file. Do not assume these operations are available on every target.

## Query the filesystem through a file

Use the `note.txt` from earlier. This program asks about the device that holds it. It never consumes a byte of the file.

```y,native
import std.fs;
match fs.open("note.txt") {
    { value: file } => {
        defer file.close()
        match file.space() {
            { value: s } => println(s.avail, " bytes available"),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

The number is a snapshot, not a reservation. The tiny file's logical size may stay six bytes while other programs change the amount of available space. A successful open does not guarantee that this filesystem can supply the counters.

## Examine the permission bits

On Linux, `mode` reports more than permission bits. Isolate the low nine bits with an octal mask. Check just the owner's read bit without assuming your machine's default file creation mask.

```y,native
import std.fs;
match fs.mode("note.txt") {
    { value: bits } => {
        let permissions = bits & 0o777
        println("owner read bit: ", (permissions & 0o400) != 0)
    },
    { error: e } => eprintln(e.code)
}
```

The result describes one bit in the metadata. It is not a test of whether this process can open the file. Attempt the operation you actually need and handle its result. `mode` observes the file; `set_mode` would change it.

## Write to standard output

Standard output already exists. It does not need an opening mode or a path. This program sends five bytes, then reports the count on the same line.

```y,native
import std.fs;
let data = b"hello"
match fs.stdout().write_all(data) {
    { value: n } => println(" (", n, " bytes)"),
    { error: e } => eprintln(e.code)
}
```

```output
hello (5 bytes)
```

`fs.stdout()` and `fs.stderr()` return writers. `fs.stdin()` returns a reader. Hand one to a function that works with streams and the same code can process a pipe or a file. See [std.io](std-io.md) for a reader you can create from memory.

## Choose an opening operation

- `create` truncates; `create_new` refuses an existing name. `open_append` adds new data at the end, creating the file if needed. `open_update` opens an existing file for both reading and writing.
- `open_path` is for opening a path without following symlinks in its components. `from_fd` transfers ownership of an existing descriptor to a file. Do not create two owners for the same descriptor.
- `copy` reads the source before truncating the destination. For an input that may be too large to hold at once, open distinct source and destination files and transfer through [std.io](std-io.md).
- `make_dir` creates one directory. `make_dirs` handles missing parents. `remove_dir` is for an empty directory, not a directory tree.

## Write one part of a buffer

Stay in your scratch directory. Reserve the new name `part.bin`. This program should refuse to replace an existing file, even on a second run.

```y,native
import std.fs;
match fs.create_new("part.bin") {
    { value: file } => {
        let buffer = b"[OK]"
        let count = file.write_from(buffer, 1, 2)
        if count < 0 {
            eprintln("write error: ", count)
        } else {
            println(count)
        }
        if let { error: e } = file.close() { eprintln(e.code) }
    },
    { error: e } => eprintln(e.code)
}
```

```output
2
```

Offset 1 is the `O` in **the buffer**, not a position in the file. The request stops before `]`. Try changing the offset to zero in a fresh directory. It still requests two bytes, but which two?

This is one transfer, not a promise that every call writes the entire span. For a positive short count, advance the buffer offset by the actual count and decrease the remaining count by the same amount. Use `write_all` for the usual case of a whole buffer, or a writer's `write_all` on a slice.

## Check what reached the file

```y,native
import std.fs;
match fs.read("part.bin", 2) {
    { value: data } => println(from_bytes(data)),
    { error: e } => eprintln(e.code)
}
```

```output
OK
```

This is a new open, starting at file offset zero. If you tried buffer offset zero above, the contents should be `[O` instead. We know the two bytes represent text because we supplied them. For arbitrary binary input, inspect the bytes instead of assuming an encoding.

## Trace a file larger than the buffer

[The byte counter](../../examples/toolkit-cli/count_bytes.y) reads into a reusable 8192-byte array. Trace a 9000-byte file assuming ordinary full reads: 8192, then 808, then 0. The same total should result from a sequence of shorter reads. Locate the check that distinguishes a negative final read from end of file.
