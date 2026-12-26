import std.par;

let p = par.pool(3);
let high = 9223372036854775807;
let low = -high - 1;
let hits = [0; 7];
p.run_chunks(high - 7, high, 3, (a: long, b: long) => {
    if (a < high - 7 || a >= b || b > high) { exit(1); };
    for i in a..b { atomic_add(hits, i - (high - 7), 1); };
});
println(hits);

// The span does not fit in a signed long, but each chunk does.
let spans = [0; 3];
p.run_chunks(low, high, high, (a: long, b: long) => {
    if (a == low && b == -1) { atomic_add(spans, 0, 1); }
    else if (a == -1 && b == high - 1) { atomic_add(spans, 1, 1); }
    else if (a == high - 1 && b == high) { atomic_add(spans, 2, 1); }
    else { exit(1); };
});
println(spans);
p.close();
