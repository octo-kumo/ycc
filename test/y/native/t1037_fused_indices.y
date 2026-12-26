def even_at(x: long, i: long) pure total -> bool {
    let keep = (i & 1) == 0;
    keep && x > 0
}
def indexed(x: long, i: long) pure total -> long {
    let tens = x * 10;
    tens + i
}
let xs = [4, 5, 6, 7, 8];
println(xs.filter(even_at).map(indexed));
println(xs.map(indexed).filter(even_at));
