// the four machine primitives in src/y/arch/math.s, reached through
// `ndef` -- the only machine code between Y and a numeric library, and
// what std/math.y's transcendentals will be written on
ndef sqrt(x: float) -> float = "y_sqrt";
ndef to_int(x: float) -> long = "y_to_int";
ndef fbits(x: float) -> long = "y_fbits";
ndef bitsf(b: long) -> float = "y_bitsf";

def is_nan(x: float) -> bool { x != x };

// sqrtsd is the hardware's own root, so it is correctly rounded: sqrt(2) is
// the double below, not one computed to a few digits
println(sqrt(4.0));
println(f"{sqrt(2.0):.17f}");
println(sqrt(0.0));
println(sqrt(1.0));
println(sqrt(1024.0));
println(sqrt(1.0e10));
println(is_nan(sqrt(0.0 - 1.0)));              // a negative root is the NaN SSE gives
println(sqrt(1.0 / 0.0));                      // and sqrt(+inf) is +inf
println(is_nan(sqrt(0.0 / 0.0)));

// to_int truncates toward zero -- not a floor, not a round
println(to_int(3.9));
println(to_int(0.0 - 3.9));
println(to_int(42.0));
println(to_int(0.5));
println(to_int(0.0 - 0.5));
println(to_int(0.0 - 0.0));
// a NaN, an infinity, or a magnitude past the largest long comes back as the
// "integer indefinite" value, the most negative long: the caller can see it
println(to_int(0.0 / 0.0));
println(to_int(1.0 / 0.0));
println(to_int(1.0e300));

// the two bit casts. 1.0 is 0x3FF0000000000000, -2.0 is 0xC000000000000000,
// and an infinity 0x7FF0000000000000
println(fbits(1.0));
println(fbits(0.0 - 2.0));
println(fbits(0.0));
println(fbits(1.0 / 0.0));
println(bitsf(4607182418800017408));
println(bitsf(0));
println(bitsf(0 - 9223372036854775807 - 1));   // -0.0
println(bitsf(9218868437227405312));           // +inf
println(fbits(bitsf(4613937818241073152)));    // 2.0, through both casts

// a float is 8 bytes like every other value, so this works now
println(sqrt(to_int(16.0) as float));
println(f"{bitsf(fbits(1.0)):.1f}");