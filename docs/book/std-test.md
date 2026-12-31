# std.test — Test a program

A test program is an ordinary Y program with a meaningful exit status. Give every check a name that still makes sense when only that line fails.

## Compare a result

```y,runnable
import std.test;
def area(w: long, h: long) { w * h }
test.ck_eq("area of a 3 by 4 card", area(3, 4), 12)
exit(test.report())
```

```output
  ok    area of a 3 by 4 card
          got 12, want 12

1 of 1 checks passed
```

The actual number comes before the expected number. Change 12 to 13 to see the report, then restore it. The report returns zero on success or one on failure. Passing it to `exit` makes a shell or CI job see the failure.

## Test the boundary

```y,runnable
import std.test;
test.group("byte input")
test.ck("largest byte", ("255" to byte) != none, "255 must fit")
test.ck("first overflow", ("256" to byte) == none, "256 must fail")
exit(test.report())
```

```output

byte input
  ok    largest byte
          255 must fit
  ok    first overflow
          256 must fail

2 of 2 checks passed
```

`ck` accepts a Boolean and a detail string. Pair the last accepted input with the first rejected one. Testing only ordinary values can miss an off-by-one error.

## Match the representation

```y,runnable
import std.test;
test.ck_bytes("line feed", "Y\n".bytes(), [89b, 10b])
exit(test.report())
```

```output
  ok    line feed
          2 B, want 2 B

1 of 1 checks passed
```

Compare bytes when encodings or line endings matter, and `ck_str` for text. `ck_near` takes integer observations and a tolerance in the same units. `checks` and `failures` return counters; the report aggregates the program's checks.

## Give a measurement a tolerance

```y,runnable
import std.test;
test.ck_near("width in pixels", 102, 100, 2)
exit(test.report())
```

```output
  ok    width in pixels
          got 102, want 100 +/- 2 (off by 2)

1 of 1 checks passed
```

The difference is 2, exactly the tolerance, so this passes. Try 103. The detail line reports how far the observation was from the target. Choose the tolerance from the requirement, not from the last result you saw.

## Count checks across groups

```y,runnable
import std.test;
test.group("trim")
test.ck_str("outer spaces", " Y ".trim(), "Y")
test.group("case")
test.ck_str("lowercase", "Y".lower(), "y")
println(test.checks(), " checks, ", test.failures(), " failed")
exit(test.report())
```

```output

trim
  ok    outer spaces
          1 chars

case
  ok    lowercase
          1 chars
2 checks, 0 failed

2 of 2 checks passed
```

A group is a label in the output. It does not reset the counters. When adding another group, keep the final `report` at the end so that an early failure still affects the process status.

## Read a group of checks

Start at `check_layout` in [the X11 checks](../../examples/x11/check.y). It verifies the relationship between a width, a height and the expected pixel count. Compare that with the running check and failure counts in [perft](../../examples/perft/perft.y). Each check should still explain the problem if it is the only one to fail.

## Fail and skip explicitly

A check that cannot continue, or that does not apply on this machine, says so directly instead of encoding the outcome in a condition:

```y
import std.test;

test bounds {
    assert 0 < 10
}

test display {
    test.skip("needs a display")
}

test layout {
    test.fail("the table and the layout disagree")
}
```

Inside a test scope, `test.fail(message)` aborts that scope and marks it failed, and `test.skip(reason)` marks it skipped and stops the rest of the scope. Pending `defer` cleanup in the scope and in the helpers it called still runs first. A skipped scope is not a passing one: reports count it separately. In an ordinary program outside a test scope, `fail` prints the message to stderr and exits 1, while `skip` prints the reason and exits 0.

## Use temporary resources

Tests that touch the filesystem should create their own path instead of a fixed name. `temp_file` and `temp_dir` return fresh paths under `$TMPDIR` (or `/tmp`), and `with_temp_file` and `with_temp_dir` remove them afterward even when the body fails:

```y,native
import std.test;
import std.fs;
let path = match test.temp_file("book-", "hello") {
    { value: p } => p,
    { error: _ } => ""
}
println(match fs.read_text(path) { { value: t } => t, { error: _ } => "error" })
test.temp_remove(path)
test.with_temp_dir((dir) => {
    let file = dir + "/note.txt"
    let _ = fs.write_text(file, "inside")
    println(match fs.read_text(file) { { value: t } => t, { error: _ } => "error" })
})
```

```output
hello
inside
```

`temp_dir(prefix)` and `temp_file(prefix, content)` return `Result<..., io.Error>`, so the caller decides how a setup failure is reported. `temp_remove(path)` ignores a path that is already gone. Use the `with_` forms when the resource should never outlive the test, and call the `Result` forms directly when a test wants to inspect setup failure.

## Inject a mock

When a function would call something slow, random or external, pass a function in and record what it was called with. `test.mock` turns a handler into a callable record whose `.f` field appends each argument to `.calls`; assign `.handler` to change the response and call `.reset()` to clear the history:

```y,runnable
import std.test;
let twice = test.mock((x: long) => x * 2)
println(twice.f(3), " ", twice.f(4))
println(twice.calls)
twice.reset()
println(twice.f(5), " ", twice.calls)
```

```output
6 8
[3, 4]
10 [5]
```

`test.mock0` counts calls with `calls: long`, and `test.mock2` records argument pairs as `(a, b)` tuples. Each mock keeps shared history in `.calls` and per-scope history in `.by_scope`, keyed by the active worker scope id. `calls_in(scope)` returns the calls made in that scope (an array, or a count for `mock0`) and `calls_here()` reads the current scope. `reset()` clears both the shared and per-scope histories.

A mock declared in a parent scope records calls from a child in the child's slice while the shared history still contains every call:

```y,native
import std.test
let calls = test.mock((x: long) => x + 1)
test.worker_scope("parent", () => {
    let _ = calls.f(1)
    test.worker_scope("child", () => {
        let _ = calls.f(2)
        println("child: ", calls.calls_here())
    })
    let _ = calls.f(3)
    println("parent: ", calls.calls_here())
})
println("shared: ", calls.calls)
println("parent: ", calls.calls_in("parent"))
println("child: ", calls.calls_in("child"))
```

```output
child: [2]
parent: [1, 3]
shared: [1, 2, 3]
parent: [1, 3]
child: [2]
```

Passing the mock's `.f` to the code under test records every call without replacing any direct function. Add explicit type arguments (or annotate the handler variable) when the handler's parameter or return type is not inferable.

## Worker events

The library also implements the event protocol used by test workers. `worker_init(path)` opens an event file in append mode (`""` discards events and `"-"` writes to stderr); `worker_scope(id, body)` writes the start and end of one scope, counts its direct assertions from `worker_check()`, and records a failure from `worker_failure(message)`; `worker_done()` writes the completion record and closes the file. `worker_hit(site)` records a coverage hit once per site.

Each record is one line with tab-separated fields:

```text
S	id
E	id	status	assertions	duration_ms
F	id	"message"
K	id	"reason"
C	site
D
```

`status` is `pass`, `fail` or `skip`; `F` and `K` quote their text as JSON strings. `worker_scope` catches a scope abort raised through `worker_failure` or `skip`, clears it, and lets a parent scope continue with later siblings. `current_scope()` returns the innermost active scope id, or `""` outside a scope. `worker_diff(got, want)` returns the bounded assertion detail, beginning with a newline and `got …, expected …`, showing the first differing line or byte when that is useful.
