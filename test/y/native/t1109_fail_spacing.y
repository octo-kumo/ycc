def neg() -> Result<long, long> { fail -1 }
def batch() -> Result<long, [long]> { fail [7, 8] }
def flag() -> Result<long, bool> { fail !false }
def fail(x: long) -> long { x + 1 }
def call() -> long { fail(9) }
def index(i: long) -> long {
    let fail = [1, 2]
    fail[0] = 3
    fail[i]
}
def subtract() -> long {
    let fail = 8
    fail -= 2
    fail - 1
}
def convert() -> str {
    let fail = 7
    fail as str
}
println(neg().fold(x => x, e => e))
println(batch().fold(x => x, e => e[1]))
println(flag().fold(x => false, e => e))
println(call(), " ", index(0), " ", subtract(), " ", convert())
