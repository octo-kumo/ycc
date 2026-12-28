# std.fs — Keep a Local Notebook

Make a small notebook with one file for the day's entries. The useful distinction is between a **path**, which names something, and an **open file**, which also has a current position. Before each step, predict what the file will contain, including the newlines.

Run these programs once each, in order, in the **same empty scratch directory**. They create, edit, rename and finally remove only the notebook you make here. Stop if a step fails. To repeat the exercise, start in another empty directory.

## Create the parent

```y,native
import std.fs;
if let { error: e } = fs.make_dir("notes") {
    eprintln(e.operation, ": ", e.code)
} else {
    println(fs.is_dir("notes"))
}
```

```output
true
```

`make_dir` expects the parent to exist and the last component to be new. The test asks about a directory, not whether there happens to be something called `notes`.

## Make a nested path

```y,native
import std.fs;
let folder = "notes/2026/april"
if let { error: e } = fs.make_dirs(folder) {
    eprintln(e.operation, ": ", e.code)
} else {
    println(fs.is_dir(folder))
}
```

```output
true
```

There was no `2026` directory. `make_dirs` creates the missing levels. Unlike the preceding step, this one also succeeds when the directories already exist. Neither operation writes an entry in the notebook.

## Write the first entry

```y,native
import std.fs;
let name = "notes/2026/april/today"
match fs.write(name, b"walk\n") {
    { value: n } => println(n),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
5
```

The byte literal contains four letters and one line feed. `write` would replace existing contents. That is fine for the first entry in a new workspace. It is the wrong choice for the next one.

## Add a second entry

```y,native
import std.fs;
let name = "notes/2026/april/today"
match fs.append(name, b"read\n") {
    { value: n } => println(n),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
5
```

The count is for **this operation**, not the length of the notebook. A second run would record another copy of the entry.

## Check the whole file

```y,native
import std.fs;
match fs.read("notes/2026/april/today", 100) {
    { value: bytes } => println(bytes == b"walk\nread\n"),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
true
```

The comparison checks all ten bytes, including the last newline. A text editor might hide that distinction. For a notebook with a strict size budget, supply the budget here rather than reading the file first and checking its size afterwards.

## Correct a single byte

Capitalize the first letter without rewriting the rest. `open_update` begins at position zero and keeps the contents. Use a writer while the file is open. Save both outcomes so that even a failing write reaches `close`.

```y,native
import std.fs;
let name = "notes/2026/april/today"
match fs.open_update(name) {
    { error: e } => eprintln(e.operation, ": ", e.code),
    { value: f } => {
        let wrote = f.writer().write_all(b"W")
        let closed = f.close()
        match wrote {
            { value: n } => println("changed ", n),
            { error: e } => eprintln(e.operation, ": ", e.code)
        }
        if let { error: e } = closed { eprintln(e.operation, ": ", e.code) }
    }
}
```

```output
changed 1
```

A write **overwrites**, it does not insert. Writing `b"WE"` would also replace the `a`. Calling `create` instead of `open_update` would shorten the file to zero bytes before writing the capital letter.

## Read from a position

```y,native
import std.fs;
import std.io;
def after_first_line(name: str) -> Result<[byte], io.Error> {
    let f = try fs.open(name)
    defer f.close()
    try f.seek(5, fs.START)
    f.read_all(100)
}
match after_first_line("notes/2026/april/today") {
    { value: bytes } => print(from_bytes(bytes)),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
read
```

`f.read_all` reads the **remaining** bytes. The path helper `fs.read` opens the file anew; it would not see this cursor. An offset of five works here only because we know the exact length of the first entry.

## Read by lines instead

```y,native
import std.fs;
match fs.read_lines("notes/2026/april/today", 100) {
    { value: lines } => {
        for line in lines { println("[", line, "]") }
    },
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

```output
[Walk]
[read]
```

The brackets show where each line ends. The line feeds are no longer part of the values. The capital `W` confirms the earlier edit. Use this helper when the file fits in memory and individual line lengths are unknown.

## Give the finished notebook a new name

```y,native
import std.fs;
let old = "notes/2026/april/today"
let saved = "notes/2026/april/saved"
if let { error: e } = fs.rename(old, saved) {
    eprintln(e.operation, ": ", e.code)
} else {
    println(fs.exists(old))
    println(fs.is_file(saved))
}
```

```output
false
true
```

We changed the name in one directory, not the data. Start with an unused destination: on some systems a rename can replace a file. These two queries check the result in our private workspace. They cannot reserve a name in a shared one.

## Remove the file you made

Check your working directory first. If you want to keep the notebook, stop here.

```y,native
import std.fs;
let name = "notes/2026/april/saved"
if let { error: e } = fs.remove_file(name) {
    eprintln(e.operation, ": ", e.code)
} else {
    println(fs.exists(name))
}
```

```output
false
```

Removing the file did not remove the `april` directory. To see what remains, list it with `fs.list_dir`.

## Remove empty directories

```y,native
import std.fs;
for name in ["notes/2026/april", "notes/2026", "notes"] {
    if let { error: e } = fs.remove_dir(name) {
        eprintln(name, ": ", e.code)
        break
    }
    println(name)
}
```

```output
notes/2026/april
notes/2026
notes
```

Work from the inside out. If something else appeared in a directory, `remove_dir` refuses to remove that nonempty directory. That is a useful stopping point, not a reason to switch automatically to recursive deletion.

**Try it.** In a new scratch directory add a third, longer entry. Which programs work unchanged? Which check is deliberately tied to the original data? Predict the effect of using `open_append` rather than `open_update` for the capital letter.
