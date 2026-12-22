// mod(a, b): the FLOORED remainder, whose sign follows the divisor. `%` is
// C's truncating one, and these are the cases
// where the two disagree plus the whole-long-range edges.
println(mod(-949, 100));
println(mod(949, 100));
println(mod(-7, 100));
println(mod(7, 100));
println(mod(0, 100));
println(mod(949, -100));
println(mod(-949, -100));
println(mod(-100, 100));
println(mod(100, 100));

// the wrap-around use the ledger wanted it for: a circular index that must
// land in 0..n-1 for every input, negative included
def wrap(i: long, n: long) -> long { mod(i, n) };
let is = [-7, -1, 0, 1, 7, 100, 101];
foreach (i in is) { println(i as str + "->" + wrap(i, 5) as str); };

// the whole long range: LONG_MIN / -1 would raise #DE under idiv, so both
// `%` and mod compile that divisor as a constant zero
let lo = -9223372036854775807 - 1;
println(mod(lo, 3));
println(mod(lo, -1));
println(mod(lo, 2));
println(mod(lo + 1, 3));
