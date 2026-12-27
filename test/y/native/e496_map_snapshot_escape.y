// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation for this map read's option box
let m: {long => long} = {}
let saved: [long?] = []
for i in 0..4 {
    m[0] = i
    let item = m[0]
    if is_some(item) { saved += item }
}
println(saved)
