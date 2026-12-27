// flags: --gc=never
// Each read snapshots presence and value, even across growth and overwrites.
let m: {long => long} = {}
for i in 0..4 {
    m[0] = i
    let before = m[0]
    let absent = m[i + 1]
    m[0] = i + 10
    let after = m[0]
    m[i + 1] = 42
    m[0] = 99
    if before != none && !is_some(absent) { println(before!, " ", after!) }
}

// The fallback is lazy and sees one miss, even inside an assignment.
let calls = 0
def initial() -> long { calls++; 5 }
for i in 0..4 { m[8] = (m[8] ?? initial()) + 1 }
println(m[8]!, " ", calls)
