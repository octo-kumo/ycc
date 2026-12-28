let order = 0
def dim(i: long) -> long {
    order = order * 10 + i
    i
}
let a = try range(6).view([dim(2), dim(3)]) catch _ => { exit(1) }
let v = try range(0).view([3, 0]) catch _ => { exit(1) }
println(a.at(1, 2, dim(4)), " ", order)
println(v[1].length, " ", v.at(2, 0, -7))
println(v.clamped(1, 1))
