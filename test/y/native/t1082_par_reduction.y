import std.par;

type Box = { count: long };
let p = par.pool(3);
let boxes: [Box] = [];
for i in 0..256 { boxes += { count: 1 }; };
let seed: Box = { count: 0 };
let total = par.arr(boxes).with_pool(p).reduce(seed, (a: Box, b: Box) => {
    a.count += b.count;
    a
});
let original = 0;
for box in boxes { original += box.count; };
println(total.count, " ", original);

// Using the same seed for each segment would combine it with itself.
let sum = par.reduce_to(par.arr(range(256)).with_pool(p), [0],
    (acc: [long], x: long) => { atomic_add(acc, 0, x); acc },
    (a: [long], b: [long]) => { a[0] += b[0]; a });
println(sum[0]);
p.close();
