// flags: --gc=never
// expect-error: 'sum' is noalloc, but allocates (this allocation)
def sum(n: long) noalloc -> long {
    let total = 0
    for i in 0..n {
        let pair = [i, i + 1]
        total += pair[1]
    }
    total
}
println(sum(3))
