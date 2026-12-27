# Results and Cleanup

A missing optional label is ordinary. A file that could not be read calls for a decision: try another file, report an error, or ask the caller to decide. Preserve enough information to make that decision.

## Describe success

```y,runnable
let answer: Result<long, str> = { value: 42 }
if let { value: n } = answer { println(n) }
```

```output
42
```

`Result<T, E>` is the built-in union `Ok<T> | Err<E>`. The first parameter is the success type. Its record has a field called `value`. Even a successful zero is distinct from an error.

## Describe failure

```y,runnable
type Problem = { message: str, at: long }
let answer: Result<long, Problem> =
    { error: { message: "bad digit", at: 3 } }
if let { error: e } = answer { println(e.message, " at ", e.at) }
```

```output
bad digit at 3
```

The second parameter is the error type. A record lets callers inspect the position without parsing a human-readable message. The error is data; making one does not automatically exit the program.

## Decide at the call site

```y,runnable
def first(xs: [str]) -> Result<str, str> {
    if xs.length == 0 { return { error: "empty list" } }
    { value: xs[0] }
}
match first([]) {
    Ok<str> item => println(item.value),
    Err<str> problem => println(problem.error)
}
```

```output
empty list
```

Try `first(["Ada"])`. The two payloads happen to be strings, but the names `value` and `error` give them distinct meanings.

## Delegate the decision

```y,runnable
def count(s: str) -> Result<long, str> {
    if let some(n) = s to long { return { value: n } }
    { error: "not a number" }
}
def double(s: str) -> Result<long, str> {
    let n = try count(s)
    { value: 2 * n }
}
if let { error: e } = double("two") { println(e) }
```

```output
not a number
```

On success `try` gives `n` the number, not another result. On failure it returns the error immediately from `double`. The multiplication is skipped. The enclosing result must be able to carry that error. It may widen several error types into a union, such as `io.Error | json.Error`. The [settings file workshop](workshop-settings.md) builds this up one failure at a time. Use `(try load()).field` to select a field from the successful payload.

## Recover here

```y,runnable
type Missing = { key: str }
def lookup() -> Result<long, Missing> {
    { error: { key: "width" } }
}
let width = try lookup() catch {
    Missing _ => 80
}
println(width)
```

```output
80
```

The catch arm supplies the same type as a successful lookup. Use this for an intentional policy, not to erase a useful diagnostic. Here 80 is the documented default for a missing width.

## Report failure without a success payload

```y,runnable
type Problem = { message: str }
def validate(n: long) -> Problem? {
    if n < 0 { return some({ message: "negative" }) }
    none
}
if let some(e) = validate(-1) { println(e.message) }
```

```output
negative
```

`void` cannot be stored in a result field. For an operation with nothing to return on success, Y libraries use an optional error. Read it carefully: **none means success**. This is the convention for many writes and closes.

## Handle several operations together

```y,runnable
type Problem = { message: str }
def require_name(s: str) -> Problem? {
    if s == "" { return some({ message: "missing name" }) }
    none
}
try {
    try require_name("Ada")
    try require_name("")
    println("both present")
} catch {
    Problem e => println(e.message)
}
```

```output
missing name
```

Each inner `try` marks a failure point. The first failure transfers control to the matching arm of the surrounding block. Only `missing name` prints. Additional arms can handle distinct error types.

## Register cleanup

```y,runnable
def visit() -> void {
    defer println("leave")
    println("inside")
}
visit()
```

```output
inside
leave
```

The deferred call runs on leaving this **block**. It prints after `inside`. A defer in a loop body runs at the end of each turn, including a turn ended by `continue` or `break`. Register cleanup immediately after acquiring a resource.

## Release in reverse order

```y,runnable
def visit() -> void {
    defer println("close file")
    defer println("flush buffer")
    println("write")
}
visit()
```

```output
write
flush buffer
close file
```

The last registration runs first. This lets a buffer finish while its file is still open. Early return and propagation by `try` also run pending cleanups. Traps and `exit` do not. If a program needs an exit code, let the work function return before calling `exit` outside it.

## Choose when to read

```y,runnable
def report() -> void {
    let n = 1
    defer println(n)
    defer { println(n) }
    n = 2
}
report()
```

```output
2
1
```

The block reads `n` at cleanup time and prints 2. The call saved its argument at registration and prints 1. Saving a reference is not a deep copy. When a close can itself fail and that failure matters, inspect the result rather than discarding it in a deferred call.
