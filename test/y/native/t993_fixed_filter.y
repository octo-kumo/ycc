// Only the input has a fixed length. The result can shrink and grow.
def even(xs: [long; 4]) -> [long] {
    println(len(xs), " ", xs.length);
    xs.filter(x => x % 2 == 0)
}
let xs: [long; 4] = [1, 2, 3, 4];
let selected = xs.filter((x, i) => i < 2);
println(typeof(selected), " ", selected.length);
selected += 5;
println(selected);
println(even(xs));
println(xs.filter(x => x > 4).length);
println(xs)
