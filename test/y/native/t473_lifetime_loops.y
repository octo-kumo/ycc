// flags: --gc=never
// The returned array belongs to the caller, even on an early loop exit.
def pick(n: long) -> [long] {
    for i in 0..n { if i == 3 { return [i, 42] } }
    return []
}
let answer = pick(8);
let out: [long] = [];
for i in 0..10 {
    let row = [i; 1000];
    if i == 1 { continue }
    if i == 5 { break }
    out += row[999]
}
println(out);
println(answer);

let ticks = 0;
while (ticks++ as str).length < 2 {}
println(ticks);
for (let i = 0; (i as str).length < 2; i += (i as str).length) { ticks++ }
println(ticks);

// The receiver is read before the element. += writes the original array
// back, while push leaves the reassignment performed by flip in place.
let dest = [8];
let original = dest;
let other = [9];
def flip(i: long) -> long { dest = other; i }
for i in 0..2 {
    let row = [i; 1000];
    dest += flip(row[300])
}
println(original, other, dest);
for i in 0..2 {
    let row = [i; 1000];
    dest.push(flip(row[300]))
}
println(original, other, dest)
