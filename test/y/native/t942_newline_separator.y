// A break separates complete statements, even around comments.
print(1) // first
/* second */
println(2)
let n = 3
def identity<T>(x: T) -> T {
    let a = x
    a
}
type Items<T> = [T]
let xs: Items<long> = [identity(n)]
let first = xs
    [0]
let value = first
    - 1
println(value)
println(
    if first == 3 { "yes" }
    else { "no" }
)
def add(x: long, y: long) -> long { x + y }
let total = add
    (1, 2)
println(total)
let strval = """
abc"""
println(strval.trim())
let data = f"""one
{total}"""
println(data)
def tail() -> long {
    let a = 3
    a
}
println(tail())
