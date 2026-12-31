# Testing in Y

Run `ycc test` for project tests or pass files and directories explicitly.
Use `--list` for discovery only, `--filter TEXT` for a substring of the full
case path, `--json` for structured reports and `--coverage` for instrumentation.
In this checkout `./ynew test` discovers the compiler units in `src/y/test/`.
`make dev SUITES=ycc-units` schedules those files in parallel. Use `ytest`
for cross-compiler parity, CLI diagnostics and intentionally invalid programs.

Choose a terminal display with `ycc test --progress=rolling`, or save it with
`ycc config set output.test_progress rolling` (also in **Output → Test progress**).
The command-line option overrides the saved preference.

- `summary` (default) prints only the final report.
- `rolling` leaves completed cases in scrollback, keeps recent failures above
  the running scope, and previews up to three upcoming cases with live counts.
- `simple` updates a single spinner and completed/total case count.

All modes finish with the same report. Redirected output, `--list` and `--json`
never include live progress. Counts exclude grouping scopes. Updates happen
between files and, on Linux with `pidfd_open`, within each worker.

Terminal reports align failure details beneath the case name and show the
outcome counts above the file, assertion and time totals. Status labels stay
readable without color. Use `--color=auto`, `--color=never` or `--color=always`
to override `diagnostics.color` for a run. A nonempty `NO_COLOR` disables
color even with `always`. Redirects keep the plain one-line summary unless
explicitly forced; JSON and case listings never receive terminal styling.

## One scope model

A source module opts in with `test { ... }` or `test name { ... }`. Inline
scopes see private declarations. Normal builds omit tests and their
imports **before** dependency loading, meta execution, generic specialization
and code generation. `test` is contextual: `import std.test;` and `test.ck(...)`
keep working. Inline workers retain declarations, not application entry
statements. A binding initialized by a call may invoke the application, so
move it into an explicit test or a factory before using it from inline tests.

Each discovered `test/**/*.y` is itself an outer scope. It imports the APIs it
uses like any other client. No wrapper, registration or reporter call:

```y
// test/counter.y
let counts: {str => long} = {}
assert counts.length == 0

test insert {
    counts["a"] = 1
    assert counts["a"] == some(1)
}

test reset {
    counts["a"] = 0
    assert counts["a"] == some(0)
}
```

A file with just assertions is a single case. A scope with children is a
group, not an extra passing case. Its direct assertions still count and can
fail the run. Identify scopes by project-relative file and nested name path;
use line and column for anonymous scopes. Reject duplicate sibling names.
Discover statically declared scopes, not blocks inside loops or functions.
Use ordinary loops for tables and library helpers for generated inputs.
Reserve `test/support/` for importable helpers and `test/fixtures/` for data
and sample programs. Discovery does not execute either. Use a
`.ycc-test-ignore` marker to exclude a directory tree, as this checkout does
for the legacy `test/` and language-server fixture corpora.

## Execution and failure boundaries

- Execute each selected parent **once**, in lexical order. Enter each selected
  child at its declaration, then resume the parent. Siblings see the same
  mutable state. No `shared` block, implicit cloning or lifecycle callbacks.
- `defer` belongs to the declaring scope. A server opened at file scope lives
  through all children; a database opened in a child is closed before the next
  child. For fresh state, call a factory inside each child.
- A filter selects matching subtrees and their ancestors, never prerequisite
  siblings. Parent statements still run in order. Keep dependent steps in one
  case if they must always run together. A list operation executes no setup.
- A failed assertion aborts that scope after cleanup; its parent can continue
  with later siblings. Failure in a parent blocks its remaining descendants;
  record them as blocked, not passed or independently failed. Preserve failures
  raised during cleanup alongside the original error.
- Standalone assertions terminate the process. Test assertions instead
  report to the current scope. Each scope body is a closure, so a failure
  can unwind helpers and their defers without restarting the parent.
- Isolate files in worker processes. Crashes, explicit exits without a completion
  event and timeouts are worker failures; cleanup cannot be guaranteed. Continue
  with other files. Workers run serially in sorted file order. On Linux the
  runner uses GNU `timeout` for both compilation and execution; `--timeout N`
  sets the limit in seconds. `YTEST_WORKER_MEM_KB` optionally limits virtual
  memory in KiB for the Linux executable only. Windows runs without these limits.

## Assertions and reports

`assert condition` and `assert condition, message` use ordinary conditional
semantics. Evaluate the condition once, and the message only on failure.
Report the original expression and location. For richer output, capture values
at their actual evaluation sites, never by replaying syntax. Preserve operand
order, short circuiting, overloads and aliasing. Eager comparisons include
bounded actual and expected values, with differing lines for multiline text
and byte positions for long values.

Worker builds bypass the program cache: neither a filtered worker nor
instrumented code can satisfy a normal compile. A private event file keeps
scope starts, ends, counts, failures, skips and coverage hits separate from
program output. Only the worker completion record confirms normal exit.
The runner aggregates these for terminal and JSON consumers. A nonzero
status means a failure, including discovery/build errors or no selected cases.

Example summary (groups excluded from case counts):

```text
FAIL  test/api.y › users › insert
  test/api.y:14:5  assert db.count() == 1
  got 0, expected 1

2 files · 4 passed · 1 failed · 1 skipped · 12 assertions · 82 ms
```

## Coverage and extension points

Opt in with `--coverage` (see [coverage](coverage.md) for the inventory
format and accuracy limits). Inventory executable project sites before dead-code removal,
including uncalled functions and untested modules. Exclude test-only code,
generated plumbing, std and dependencies by default. Map specializations back
to original source sites. Merge worker hits by site, not by averaging ratios.
Report covered/total and missing source ranges per file and overall.

Start with executable lines, function entries and branch outcomes. Count both
outcomes of conditions, loop continuation/exit, match arms, short-circuit
paths, option fallback and Result propagation. Do not count compiler-internal
branches. Preserve site spans and kinds for later statement/condition views,
LCOV, HTML and thresholds. Mark incomplete worker data rather than assuming
unreported sites were executed.

`std.test` provides `fail`, `skip`, temporary resources and callable mocks.
Use `test.mock(handler)` and pass `m.f` to the code under test. Inspect
`m.calls` for shared history or `m.calls_here()` for just the current scope.
Use injected functions before considering replacement of direct calls
(which must account for inlining, restoration and concurrency). Snapshots need
explicit updates. Property generators can report seeds; expected crashes and
compile failures can use subprocess helpers. Benchmarks and compiler parity
checks stay separate. Migrate existing `ck*`/`report` users only when their
continue-on-failure behavior and output contracts have a replacement.
