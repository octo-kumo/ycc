# Project coverage in Y

Coverage is opt-in through `ycc test --coverage`. The implementation lives in
[`src/y/test_coverage.y`](../../src/y/test_coverage.y); the runner owns the CLI
flag, the compiler owns worker instrumentation, and workers emit hits through
`std.test.worker_hit(site)`.

## Inventory model

An inventory is built once by the runner from project sources before worker
compilation. Sites are keyed by a stable id, so the same source site hit from
several workers or generic specializations is merged once:

```text
<absolute-file>:<line>:<column>:<kind>
```

A site in the inventory carries `id`, `file`, `kind`, `line`, `col`,
`end_line` and `end_col`, preserving source spans for later statement,
condition, LCOV or HTML views. Site kinds start with:

| Kind | Meaning |
|---|---|
| `line` | Executable statement line (including a function's declaration line for single-line bodies) |
| `func` | Function entry |
| `if_true`, `if_false`, `ternary_true`, `ternary_false`, `assert_true`, `assert_false` | Condition outcomes |
| `while_body`, `while_exit`, `for_body`, `for_exit`, `foreach_body`, `foreach_exit` | Loop body/continuation and exit |
| `and_short`, `and_rhs`, `or_short`, `or_rhs` | Short-circuit left outcome / right operand path |
| `fallback_some`, `fallback_none` | `??` option fallback |
| `match_arm_<n>` | Match arm outcome |
| `try_ok`, `try_err` | Result propagation success/failure |

Inventory scanning excludes test scopes (`test { ... }` and `test name { ... }`),
files under `test/`, `std/`, generated plumbing/meta blocks, build output and
dependencies by default. A project root containing `.ycc-test-ignore` is skipped
during recursive source discovery. Sources are discovered from `y.toml`'s
`[package] src` roots, `lib`/`bin` entries, or `src/` (with a project-wide
recursive fallback), so modules that no test imports are still counted.

The inventory file is line-oriented TSV:

```text
ycc-coverage 1
s<TAB>id<TAB>file<TAB>kind<TAB>line<TAB>col<TAB>end_line<TAB>end_col
```

Paths and ids are absolute and normalized; fields escape `\`, tab and newline.
Workers read the inventory and never write it, so parallel workers do not race.

## Worker instrumentation

`ycc test --coverage` calls `prepare(inventory_path, root, extras)` once, then
passes `--test-coverage=<inventory_path>` to every worker compilation. On a
worker compile the driver:

1. loads the inventory in `coverage_configure_worker(path)`;
2. calls `instrument_ast(stmts)` before worker scope lowering; this wraps
   project statements, function entries, condition branches, loop bodies and
   match arms with `YTestRuntime.worker_hit("<site>")`;
3. lets native branch emitters record short-circuit and `try` outcomes at the
   actual control-flow edges (using `coverage_site(line, col, kind)`), keeping
   flow narrowing and evaluating each operand once.

Test scopes and worker-scope bodies are skipped by AST instrumentation. Since
site ids are derived from original source locations, every specialization of a
generic function reports the same original site.

## Events and merging

Workers append `C<TAB><site_id>` records to their event file alongside the
scope `S`/`E`/`F`/`K`/`D` records. The runner passes the event files (and the
paths of workers that failed, timed out or never wrote `D`) to:

* `finish(inventory_path, event_paths, incomplete_events)` — terminal report;
* `finish_json(inventory_path, event_paths, incomplete_events)` — JSON report.

Hits are merged as a set by site id across all worker event files. Coverage is
never averaged across workers: a site is covered if any worker reported it.
Sites in an incomplete run are marked incomplete rather than assumed executed
or silently treated as uncovered; the report carries `"complete": false` (and a
warning line in the terminal view).

## Reporting and API

`cov_report(inventory_path, event_paths, incomplete_events)` returns a `CovReport`
with per-file `covered`/`total`, missing source line ranges (compressed
consecutive runs) and overall line, function and branch covered/total counts.
Missing lines are followed by the kinds and spans of unhit functions and
branch paths. `cov_render` and `cov_render_json` format a report;
`prepare`, `finish` and `finish_json` are the
runner-facing convenience entry points.

The runner and compiler exchange the inventory through a private scratch
directory. This keeps the same protocol in the native compiler and C seed.

## Scope and limits

The inventory uses token and statement boundaries, not a type check of every
unused module. Multiline expressions, generated code and declarations with
complex initializers can therefore give approximate line totals.
Coverage measures the project executable sites described above; compiler
internal branches and runtime code are not counted. Branch coverage currently
tracks source-level conditions, loops, match arms, short-circuit/fallback paths
and Result propagation. Incomplete worker runs mark the report incomplete
rather than treating missing reports as definitive misses.
