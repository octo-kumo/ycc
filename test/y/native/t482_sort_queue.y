// sort is stable and n log n; shift and a queue of steady length cost the same
// however long the array is. The sizes would take minutes if either were not.
type R = { key: long, id: long };
let seed = 1;
def rnd(n: long) -> long { seed = (seed * 1103515245 + 12345) & 2147483647; (seed >> 8) % n };
let calls = 0;
def order(a: R, b: R) -> long { calls++; a.key - b.key };
def check(n: long, keys: long) -> void {
    let xs: [R] = [];
    for i in 0..n { xs += { key: rnd(keys), id: i }; };
    let ys = xs.sorted(order);
    xs.sort(order);
    let ok = len(xs) == n;
    for i in 1..n {
        let a = xs[i - 1];
        let b = xs[i];
        if (a.key > b.key || (a.key == b.key && a.id >= b.id) || ys[i] != b) { ok = false; };
    };
    if (!ok) { println("unsorted ", n, " ", keys); };
};
foreach (n in [0, 1, 2, 15, 16, 17, 31, 32, 33, 47, 100, 257, 1000]) { check(n, 1); check(n, 7); check(n, 1000000); };
calls = 0;
let down: [R] = [];
for i in 0..20000 { down += { key: -i, id: i }; };
down.sort(order);
println(down[0].id, " ", down[19999].id, " ", calls < 1500000);
let bytes_: [byte] = [];
for i in 0..300 { bytes_ += (i * 7 & 255) as byte; };
bytes_.sort((a, b) => (b as long) - (a as long));
println(bytes_[0], " ", bytes_[299], " ", len(bytes_));

let q: [long] = [];
for i in 0..400000 { q.push(i); };
let alias = q;
let sum = 0;
while (len(q) > 1) { sum += q.shift()!; };
println(sum, " ", alias);
q.push(7);
q.unshift(5);
q.insert(1, 6);
println(alias, " ", alias.remove(1), " ", alias.pop()!, " ", alias);
let before = heap_used();
for i in 0..200000 { q.push(i); sum += q.shift()!; };
println(heap_used() - before < 200, " ", q);
let names: [str] = [];
for i in 0..40 { names.push("n" + i as str); if (i % 3 != 0) { names.shift(); }; };
println(names);
let small: [byte] = [1, 2, 3];
for i in 4..60 { small.push(i as byte); small.shift(); };
small.unshift(9);
println(small);
let empty: [long] = [];
println(empty.shift());
