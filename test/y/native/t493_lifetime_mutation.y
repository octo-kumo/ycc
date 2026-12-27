// flags: --gc=never
// Each of these needs storage with identity, even at a constant index.
let sum = 0
for i in 0..3 {
    let pair = [i, i + 1]
    pair[0]++
    pair[1] += 5
    sum += pair[0] + pair[1]
}
println(sum)
for i in 0..3 {
    let pair = [i, i + 1]
    let other = pair
    other[0] = 42
    sum += pair[0] + pair[i % 2]
}
println(sum)
for i in 0..3 {
    let pair = [i, i + 1]
    let read = () => pair[1]
    sum += read()
}
println(sum)
