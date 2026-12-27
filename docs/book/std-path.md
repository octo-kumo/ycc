# std.path — Work with path names

A path string is not an open file. These operations work on slash-separated text without consulting the filesystem. That makes them useful even when constructing a name for output that does not yet exist.

## Join a folder and a name

```y,runnable
import std.path;
println(path.join("reports/", "may.txt"))
```

```output
reports/may.txt
```

The result is `reports/may.txt`, with one separator at the join. An absolute second path replaces the first. Try `"/may.txt"` before using this function with user-supplied components. Joining does not resolve `..` or check containment.

## Spot an absolute component

```y,runnable
import std.path;
println(path.join("reports", "/may.txt"))
println(path.join("reports", "../may.txt"))
```

```output
/may.txt
reports/../may.txt
```

The first line drops the directory. The second retains the literal parent component. Neither operation asks the operating system which file would open. If your input should be a simple filename, check that requirement separately.

## Split off a directory

```y,runnable
import std.path;
let p = "reports/2026/may.txt"
println(path.dirname(p))
println(path.basename(p))
```

```output
reports/2026
may.txt
```

These return `reports/2026` and `may.txt`. For a bare filename the directory is `.`. Trailing slashes are ignored except at the root. No file existence check is made.

## Replace the last suffix

```y,runnable
import std.path;
let name = "tables.v2.csv"
println(path.stem(name) + ".json")
```

```output
tables.v2.json
```

Only the last extension is removed. `extension` gives `csv` without the dot. A leading dot in `.profile` is part of the name. Both operations work on the basename; rejoin the directory if you need to preserve it.

## Distinguish a leading dot from a suffix

Predict which call below will put a word between the brackets.

```y,runnable
import std.path;
println("[", path.extension(".profile"), "]")
println("[", path.extension(".profile.bak"), "]")
```

```output
[]
[bak]
```

The first dot is at the start of the basename. It does not introduce an extension. In the second name a later dot separates `bak` from `.profile`. Try `"archive."`. It also has an empty extension, but `path.stem` removes the trailing dot. An empty extension alone cannot tell you how the original name was spelled.

## Keep the parent when renaming

```y,runnable
import std.path;
let source = "reports/tables.v2.csv"
let target = path.stem(source) + ".json"
println(path.join(path.dirname(source), target))
```

```output
reports/tables.v2.json
```

The new name is `reports/tables.v2.json`. No file has been renamed yet. Use [std.fs](std-fs.md) to perform an operation on disk. Try the same steps with `".profile"` and note the explicit `./` for the current directory.
