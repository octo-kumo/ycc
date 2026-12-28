type Fault = { code: long }
let count = 0
def fail_inside() -> Result<void, Fault> {
    defer { count += 100 }
    region {
        defer { count += 10 }
        heap { fail {code: 3} }
    };
}
def propagate() -> Result<void, Fault> {
    defer { count += 1 }
    try fail_inside();
}
try propagate() catch e => println(e.code)
println(count)
def negative() -> Result<long, long> { fail -1 }
println(negative().fold(n => n + 100, e => e))
