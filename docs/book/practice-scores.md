# Practice: Validate a Score Sheet

A teacher gives you a list of scores, one per line. A score is a whole number between 0 and 100 inclusive. Surrounding spaces are fine. A blank line is not a score. Report the first bad line, with a line number starting at one. Never silently turn bad input into zero.

Begin by deciding what the two **successful** edge cases look like. Then choose one failure of each kind. We will use `"0"`, `" 100 "`, `"?"` and `"101"`.

## Separate syntax from the rule

```y,runnable
for text in ["0", " 100 ", "?", "101"] {
    println(text.trim() to long)
}
```

```output
0
100
none
101
```

Trimming removes the spaces. Conversion succeeds for 101. This is the right behavior for an integer parser but not yet the right behavior for a score reader. Which of the four results has no integer payload to inspect?

## Write the rule independently

```y,runnable
def valid(score: long) -> bool {
    0 <= score && score <= 100
}
for n in [-1, 0, 100, 101] { println(valid(n)) }
```

```output
false
true
true
false
```

Try replacing only the second `<=` with `<`. One answer changes. This short test is enough to tell which end of the interval is wrong.

## Explain why a single line failed

A caller needs to distinguish “not a number” from “number outside the interval”. A bare option cannot carry that distinction. Give a successful result the integer and an unsuccessful result a message.

```y,runnable
def score(text: str) -> Result<long, str> {
    let some(n) = text.trim() to long else {
        return { error: "expected an integer" }
    }
    if n < 0 || n > 100 {
        return { error: "outside 0..100 inclusive" }
    }
    { value: n }
}
for text in ["0", " 100 ", "?", "101"] {
    match score(text) {
        { value: n } => println("accepted ", n),
        { error: reason } => println(reason)
    }
}
```

```output
accepted 0
accepted 100
expected an integer
outside 0..100 inclusive
```

The guard exits only if conversion failed. A present zero reaches the next line. The range check rejects the two ways to be **outside** the valid interval. The same rule was written in terms of being inside it in the previous step.

## Give lines human numbers

```y,runnable
let sheet = "80\n\n100\n"
for i, line in sheet.lines() {
    println(f"{i + 1}: [{line}]")
}
```

```output
1: [80]
2: []
3: [100]
```

The empty line in the middle is significant. A single newline after the last score merely ends that line. Filtering out empty entries before numbering would both hide a bad input and move the next score to the wrong line.

## Stop at the first bad line

Now the line parser can stay ignorant of the file. A second function knows the position and can attach it to an error. Save the whole listing as `scores.y`.

```y,runnable
type Problem = { line: long, reason: str }

def score(text: str) -> Result<long, str> {
    let some(n) = text.trim() to long else {
        return { error: "expected an integer" }
    }
    if n < 0 || n > 100 {
        return { error: "outside 0..100 inclusive" }
    }
    { value: n }
}

def read_scores(text: str) -> Result<[long], Problem> {
    let scores: [long] = []
    for i, line in text.lines() {
        match score(line) {
            { value: n } => { scores += n; },
            { error: why } => {
                return { error: { line: i + 1, reason: why } }
            }
        }
    }
    { value: scores }
}

match read_scores("80\n?\n101\n") {
    { value: scores } => println(scores),
    { error: e } => println(f"line {e.line}: {e.reason}")
}
```

```output
line 2: expected an integer
```

The first score was collected. The bad line returned from `read_scores`, so nobody saw a partial list and line 3 was not inspected. A plain `try score(line)` would have the wrong error type: this caller has work to do on failure.

## Check your reader

Make each change to the last call, not to the parser:

- Replace `?` with `90`. Now the failure is on line 3.
- Replace `101` with `100` too. The result is `[80, 90, 100]`.
- Give the reader an empty string. There are no lines, so the result is an empty array. Decide whether the teacher would accept this. If not, return an explicit error before the success return.
- Supply `"0\n0\n"`. A result with two zeroes is different from no scores at all.

For a real file, change only the source of the text. [std.fs](std-fs.md) covers a bounded read, and [std.test](std-test.md) shows how to keep these checks after the program grows.
