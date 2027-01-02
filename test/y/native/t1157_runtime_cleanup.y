// Distinct call sites, not just loop iterations: warm the online size
// pass for two, three and four stack arguments. Force allocation with a
// previous argument live across every call, then check argument order.
def check(log: [str], tag: str, text: str, middle: str, span: [long]) -> void {
    assert text == tag + "abc" && middle == "bc"
    assert span == [20, 30]
    log += tag
}

def collect(log: [str], tag: str, s: str, xs: [long]) -> void {
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
    check(log, tag, tag + s, s[1:3], xs[1:3])
}

let log: [str] = []
for i in 0..8 { collect(log, i as str, "abc", [10, 20, 30, 40]) }
assert len(log) == 72
for i in 0..len(log) {
    let slot = min(len(log) - 1, max(i, 0))
    assert log[slot] == (i / 9) as str
}
println("ok")
