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
