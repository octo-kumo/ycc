// flags: -Osize
// Exercise both the cold assignment and the shared leaf. The latter must
// consume exactly two saved words, preserving a pending outer assignment.
def scatter(xs: [long], i: long, n: long) -> long {
    xs[i] = n
    xs[i + 1] = n + 1
    xs[i + 2] = n + 2
    xs[i + 3] = n + 3
    xs[i + 4] = n + 4
    xs[i + 5] = n + 5
    xs[i + 6] = n + 6
    xs[i + 7] = n + 7
    xs[i + 8] = n + 8
    xs[i + 9] = n + 9
}
let xs: [long] = [0; 12]
let other: [long] = [1, 2, 3]
other[1] = scatter(xs, 1, 4294967296)
assert other == [1, 4294967305, 3]
assert xs[0] == 0 && xs[11] == 0
for i in 1..11 { assert xs[i] == 4294967295 + i }
println("ok")
