// The propagating function infers one success type and two error types.
// The typed catch does not add any errors to its caller.
type Missing = { name: str }
type Bad = { code: long }
let events: [str] = []
def read(n: long) {
    if n < 0 { fail {name: "input"} }
    if n == 0 { return 3 }
    n + 10
}
def store(n: long) -> Result<void, Bad> {
    defer { events += "store" }
    if n == 3 { fail {code: 23} }
    if n == 11 { return; }
    events += "write";
}
def run(n: long) {
    defer { events += "run" }
    let value = try read(n)
    try store(value)
    try store(11);
}
def handle(n: long) {
    try run(n) catch {
        Missing e => println(e.name),
        Bad e => println(e.code)
    }
}
for i in -1..3 { handle(i) }
println(events)
let fallback = try read(-1) catch e => len(e.name)
println(fallback)
let e = "outer"
try { try store(3); } catch e => { if e.code == 23 { println(e.code) } }
println(e)

let count = 0
def once(n: long) {
    count += 1
    try read(n)
}
println(once(1).fold(x => x + 1, err => len(err.name)))
println(once(-1).fold(x => x + 1, err => len(err.name)))
println(count)
println(store(11).fold(() => "ok", err => "bad"))
println(store(3).fold(() => 0, err => err.code))
match store(11) {
    Ok<void> _ => println("unit"),
    Err<Bad> err => println(err.error.code)
}
def fail(x: long) -> long { x + 1 }
println(fail(4))
def name_test() -> long {
    let fail = 10
    fail += 2
    fail - 1
}
println(name_test())
def isolated() {
    let cb = (x: long) => { if x < 0 { fail {code: 8} } x }
    cb(-1).fold(x => x, err => err.code)
}
println(isolated())
