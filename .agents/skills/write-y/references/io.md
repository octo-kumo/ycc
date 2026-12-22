# CLI and I/O

Use `print` for a prompt and `println` for a complete line. Use `eprint` and `eprintln` for diagnostics. All four concatenate their arguments without spaces. Only the line variants accept zero arguments.

`readline()` returns a `str?` without the LF. A blank line is `some("")` and EOF is `none`. The loop can release each line before reading the next one and runs with `--gc=never`.

```y
while true {
    print("Name? ")
    let name = readline()
    if name == none { break }
    println(f"Hello, {name!}!")
}
```

Import each module used directly, e.g. `import std.io;` to name `io.Err`. Prefer bounded reads. Run the example with `ycc run --gc=auto lines.y -- lines.y`. Keep error details until the CLI boundary.

```y
// --gc=auto
import std.fs;
import std.io;
def lines(path: str) -> io.CountResult {
    let xs = try fs.read_lines(path, 1048576);
    { value: len(xs) }
}
def main(args: [str]) {
    if len(args) != 2 { eprintln("usage: lines FILE"); return 2 }
    match lines(args[1]) {
        io.Count {value} => { println(value); 0 },
        io.Err {error} => { eprintln(f"{error.operation} {error.code}"); 1 }
    }
}
exit(main(argv()))
```

## Files and streams

- `io.CountResult`, `BytesResult`, `TextResult`, `StringsResult` pair `io.Count`/Bytes/Text/Strings (.value holds long/[byte]/str/[str]) with `io.Err` (.error holds `{operation: str, code: long}`). `io.LIMIT` means too large. If absence suffices use `io.text_option(result)` etc. For `io.Error?`, none means success.
- `fs.read(path,limit)`, `read_text`, `read_lines` → bytes/text/strings results. `fs.write(path,b)`, `write_text(path,s)` truncate, `append`/`append_text` extend. These and `fs.copy(src,dst)` return CountResult.
- `fs.exists(p)`, `is_file`, `is_dir` → bool. `list_dir(p)` → sorted names via StringsResult. `size(p)`, `mode(p)` → CountResult. `make_dirs(p)`, `rename(src,dst)`, `remove_file(p)`, `remove_dir(p)` → Error?.
- `let f = try fs.open(path);` inside an I/O result function gives an owned File. Otherwise match `fs.Opened {value}` / `io.Err {error}`. Modes r/w/a/x (read/truncate/append/create new), add + for both directions. `defer fs.close(f);` for cleanup, close explicitly and check errors when writes matter. `fs.reader(f)`, `fs.writer(f)` borrow until close. `fs.seek(f,offset,fs.START)` → CountResult.
- `fs.space(f)` → fs.SpaceInfo (.value.total/used/avail in bytes) | io.Err. On Linux `linux.open_path(p)` opens without following symlinks, `linux.mount_id(f)` → io.CountResult.
- `fs.stdin()` is a Reader, `fs.stdout()`/`stderr()` Writers. `io.copy(dst,src)`, `io.write_all(dst,b)` → CountResult. `io.read_exact(src,n)`, `io.read_all(src,limit)` → BytesResult. These leave streams open.
- For loops reuse `let b = io.buffer(n);` or `let b: [byte] = [0; 8192];`. `fs.read_into(f,b,0,len(b))`, `fs.write_from(f,b,off,count)`, `src.read(b,off,count)`, `dst.write(b,off,count)` return long. Negative = error, zero on nonempty read = EOF. Advance by actual count. Short transfers are normal.

## Arguments, paths, processes

- `args.parser("app","summary",[{long:"out",short:"o",kind:args.STR,help:"file"}],"INPUT")` → p. Also BOOL, NUM. `args.parse(p,argv())` skips program. Match `args.Success {value}` (value.positional, `args.has(value,"out")`, `get_str(value,"out","-")`, `get_long(value,"n",1)`), `args.Help {text}`, `args.Failure {error}` (error.message).
- `env.get(name)` → str?, `cwd()` → io.TextResult, `chdir(p)` → io.Error?. Slash paths via `path.dirname(p)`, `basename`, `stem`, `extension` (no dot), `join(a,b)` (absolute b replaces a).
- `process.command(program,["arg"])` keeps arguments separate. Reserve `process.shell(script)` for trusted scripts. `process.run(cmd)` → process.Exited (.value.code/signal, including nonzero exit) | io.Err. `process.succeeded(result)` checks zero exit. `process.capture(cmd,b"",limit)` → process.Captured (.value.status/stdout/stderr, outputs [byte]) | process.CaptureFailed (.error.operation/code/status).

## Tests

```y
import std.test;
test.ck_eq("sum", [2,3].reduce((a,x) => a+x, 0), 5);
test.ck("reject overflow", ("256" to byte) == none, "");
exit(test.report())
```

`ck_eq` compares longs, `ck_near(name,got,want,tol)` also takes longs. Use `ck_str`, `ck_bytes` or `ck(name,ok,detail)`. Report returns 0 on success, 1 on failure.
