// Scalar specialization must retain signed comparisons and wrapping arithmetic.
let high = 9223372036854775807;
let low = -high - 1;
println(high + 1 == low, low - 1 == high, low * -1 == low, high * 2 == -2);
println(low < 0, high > low, low <= low, high >= high);
let n = high;
n++;
println(n == low);
n -= 1;
println(n == high);
println(2 + 0.5, "number " + 7, [1, 2] + 3);
foreach (v in [-2097153, -2097152, -2097151, 0, 2097151, 2097152, 2097153,
    -4611686018427387905, -4611686018427387904, -4611686018427387903,
    4611686018427387902, 4611686018427387903, 4611686018427387904]) {
    println(v, v + 1, v - 1);
};

// The uncollected seed must not retain a box per hash operation.
let h = 2654435761;
let before = heap_used();
for i in 0..1024 { h = (h * 16777619 + i) & 1073741823 }
let used = heap_used() - before;
println(h, " ", used < 1024);
