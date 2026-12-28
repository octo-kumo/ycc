// Conversions belong inside the selected arm. A plain success or
// fallback into a union needs its own tag, not a bare primitive.
type Value = long | str
def number(n: long) -> Result<long, str> {
    if n < 0 { fail "no" }
    n
}
def mixed(i: long) -> Result<Value, str> {
    if i == 0 { fail "bad" }
    if i == 1 { return 6 }
    "ok"
}
def value(n: long) -> Value { n }
def describe(v: Value) -> str { match v { long n => n as str, str s => s } }
for i in [-1, 10] {
    let x = number(i).fold(n => value(n), err => err)
    let y = number(i).fold(n => n, err => value(len(err)))
    println(describe(x), " ", describe(y))
}
for i in 0..3 {
    let x = try mixed(i) catch _ => 71
    let y = try mixed(i) catch { str _ => 72 }
    println(describe(x), ":", describe(y))
}

def missing() -> Result<() -> long, long> { fail 73 }
def recover() { try missing() catch e => () => e }
println(recover()())
