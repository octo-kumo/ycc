// The final string goes above an already evaluated record and integer.
// Allocate in the callee, then read the earlier arguments and mutate the
// shared record. Keep both an outer argument and a result live throughout.
type Log = { text: str, visits: long }

def append(log: Log, expected: long, suffix: str) -> long {
    let next = log.text + suffix
    assert log.visits == expected
    log.text = next
    log.visits++
    len(next)
}

def collect(log: Log, n: long) -> long {
    let total = append(log, n, "abc")
    total += append(log, n + 1, "abc")
    total += append(log, n + 2, "abc")
    total += append(log, n + 3, "abc")
    total += append(log, n + 4, "abc")
    total += append(log, n + 5, "abc")
    total += append(log, n + 6, "!")
    total
}

def combine(a: long, b: long, c: long) -> long { a + b * 100 + c * 100000 }
let log: Log = { text: "", visits: 0 }
assert combine(4294967296, collect(log, 0), collect(log, 7)) == 4316475496
assert log.visits == 14 && log.text == "abcabcabcabcabcabc!abcabcabcabcabcabc!"
println("ok")
