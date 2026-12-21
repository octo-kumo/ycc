// Only the input has a fixed length. The result can shrink and grow.
def even(xs: [long; 4]) -> [long] {
    print(len(xs), " ", xs.length);
    xs.filter(x => x % 2 == 0)
}
let xs: [long; 4] = [1, 2, 3, 4];
let selected = xs.filter((x, i) => i < 2);
print(typeof(selected), " ", selected.length);
selected += 5;
print(selected);
print(even(xs));
print(xs.filter(x => x > 4).length);
print(xs)
