# CLI and I/O

Use `print` for a prompt and `println` for a complete line. Use `eprint` and `eprintln` for diagnostics. All four concatenate their arguments without spaces. Only the line variants accept zero arguments.

`readline()` returns a `str?` without the LF. A blank line is `some("")` and EOF is `none`. The loop releases each line before reading the next one, without a collector.

```y
while true {
    print("Name? ")
    let name = readline()
    if name == none { break }
    println(f"Hello, {name!}!")
}
```

Import each module used directly, e.g. `import std.io;` to name `io.Error`. Prefer bounded reads. Run the example with `ycc run lines.y -- lines.y`. Keep error details until the CLI boundary.

```y
import std.fs;
import std.io;
def lines(path: str) -> Result<long, io.Error> {
    let xs = try fs.read_lines(path, 1048576);
    { value: len(xs) }
}
def main(args: [str]) {
    if len(args) != 2 { eprintln("usage: lines FILE"); return 2 }
    match lines(args[1]) {
        { value } => { println(value); 0 },
        { error } => { eprintln(f"{error.operation} {error.code}"); 1 }
    }
}
exit(main(argv()))
```

## Files and streams

- Fallible operations return `Result<T, io.Error>` (`{ value: T } | { error: io.Error }`, where `io.Error` is `{ operation: str, code: long }`). Void-returning fallible operations return `Result<void, io.Error>`. `io.LIMIT` means too large.
- `fs.read(path,limit)`, `read_text`, `read_lines` → `Result<[byte] | str | [str], io.Error>`. `fs.write(path,b)`, `write_text(path,s)` truncate, `append`/`append_text` extend. These and `fs.copy(src,dst)` return `Result<long, io.Error>`.
- `fs.exists(p)`, `is_file`, `is_dir` → bool. `list_dir(p)` → sorted names via `Result<[str], io.Error>`. `size(p)`, `mode(p)` → `Result<long, io.Error>`. `make_dirs(p)`, `rename(src,dst)`, `remove_file(p)`, `remove_dir(p)` → `Result<void, io.Error>`.
- `let f = try fs.open(path);` inside a `Result<..., io.Error>` function gives an owned `File`. Modes r/w/a/x (read/truncate/append/create new), add + for both directions. `defer f.close();` for cleanup, close explicitly and check errors when writes matter. `f.reader()`, `f.writer()` borrow until close. `f.seek(offset,fs.START)` → `Result<long, io.Error>`.
- `f.space()` → `Result<fs.Space, io.Error>` (`total`/`used`/`avail` in bytes). On Linux `fs.open_path(p)` opens without following symlinks, `fs.mount_id(f)` → `Result<long, io.Error>`.
- `fs.stdin()` is a Reader, `fs.stdout()`/`stderr()` Writers. `io.copy(dst,src)`, `w.write_all(b)` → `Result<long, io.Error>`. `r.read_exact(n)`, `r.read_all(limit)` → `Result<[byte], io.Error>`. These leave streams open.
- For loops reuse `let b = io.buffer(n);` or `let b: [byte] = [0; 8192];`. `f.read_into(b,0,len(b))`, `f.write_from(b,off,count)`, `src.read(b,off,count)`, `dst.write(b,off,count)` return long. Negative = error, zero on nonempty read = EOF. Advance by actual count. Short transfers are normal.

## Arguments, paths, processes

- `args.parser("app","summary",[{long:"out",short:"o",kind:args.STR,help:"file"}],"INPUT")` → `Parser`. Also BOOL, NUM. `p.parse(argv())` skips program and returns `Result<args.Parsed, args.Error>` (with `.help: str?` for `--help`). Methods: `a.has("out")`, `a.get_str("out","-")`, `a.get_long("n",1)`.
- `env.get(name)` → `str?`, `env.cwd()` → `Result<str, io.Error>`, `env.chdir(p)` → `Result<void, io.Error>`. Slash paths via `path.dirname(p)`, `basename`, `stem`, `extension` (no dot), `join(a,b)` (absolute b replaces a).
- `process.command(program,["arg"])` keeps arguments separate. Reserve `process.shell(script)` for trusted scripts. `cmd.run()` → `Result<process.Status, io.Error>` (`code`/`signal`, including nonzero exit). `process.succeeded(result)` checks zero exit. `cmd.capture(b"",limit)` → `Result<process.Output, process.Error>`.

## Tests

```y
import std.test;
test.ck_eq("sum", [2,3].reduce((a,x) => a+x, 0), 5);
test.ck("reject overflow", ("256" to byte) == none, "");
exit(test.report())
```

`ck_eq` compares longs, `ck_near(name,got,want,tol)` also takes longs. Use `ck_str`, `ck_bytes` or `ck(name,ok,detail)`. Report returns 0 on success, 1 on failure.
