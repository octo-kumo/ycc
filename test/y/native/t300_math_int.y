// integers and bit tricks
import math;

println(math.min(3, 9));
println(math.min(0 - 4, 0 - 4));
println(math.max(3, 9));
println(math.abs(0 - 7));
println(math.abs(7));
println(math.clamp(15, 0, 10));
println(math.clamp(0 - 15, 0, 10));
println(math.clamp(5, 0, 10));
println(math.sign(0 - 5));
println(math.sign(0));
println(math.sign(5));

println(math.gcd(462, 1071));
println(math.gcd(0, 0));
println(math.gcd(0 - 12, 18));
println(math.lcm(4, 6));
println(math.lcm(0, 5));

println(math.isqrt(0));
println(math.isqrt(1));
println(math.isqrt(2));
println(math.isqrt(15));
println(math.isqrt(16));
println(math.isqrt(2147483647));
println(math.isqrt(4611686018427387904));

println(math.popcount(0));
println(math.popcount(255));
println(math.popcount(0 - 1));
println(math.popcount(0 - 2));

println(math.ctz(1));
println(math.ctz(8));
println(math.ctz(0 - 1));
println(math.ctz(0));
println(math.clz(1));
println(math.clz(255));
println(math.clz(0 - 1));
println(math.clz(0));
// clz and ctz must agree about the same bit: clz + ctz = 63 for a non-zero x
println(math.clz(8) + math.ctz(8));

println(math.next_pow2(0));
println(math.next_pow2(1));
println(math.next_pow2(5));
println(math.next_pow2(1024));
println(math.next_pow2(1025));

// properties, checked rather than just printed
let ok = true;
let i = 1;
while (i < 200) {
    if (math.next_pow2(i) < i) { ok = false; };
    if (math.next_pow2(i) >= 2 * i) { ok = false; };
    if (math.clz(i) + math.ctz(i) != 63) { ok = false; };
    if (math.isqrt(i * i) != i) { ok = false; };
    if (math.gcd(i, i + 1) != 1) { ok = false; };
    i = i + 1;
};
println(ok);