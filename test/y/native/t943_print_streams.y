print("n=", 42)
println(", ok=", true)
print([1, 2])
println()
print(1.25)
println("!")
def delayed() {
    let n = 1
    defer println("end ", n)
    defer print("start ", n, " ")
    n++
    println(n)
}
delayed()
