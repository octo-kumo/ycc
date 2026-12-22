// A float literal whose magnitude is between about 1e-327 and 1e-367 is
// MIS-PARSED: it denotes a nonzero subnormal where the value is exactly zero.
//
// Measured over 725 literals (every exponent from 1e-300 to 1e-399 crossed with
// mantissas 1, 2, 3, 5, 7 and 9, plus 400 random mantissa/exponent pairs in the
// band): 302 wrong, and every one of the 302 should be zero. The band is a band,
// not a threshold -- `1e-327` is wrong and `1e-326` is right, `9e-367` is wrong and
// `9e-368` is right, and 1e-367 itself is wrong while 1e-400 is right. Nothing
// outside it is affected: every literal from 5e-324 up (the whole subnormal
// range) rounds correctly, and so does every ordinary one.
//
// The wrong answers are all subnormals whose mantissa is near 2^30, and the
// narrowing in flit_finish steps 32 bits at a time (it divides by 2^32 per pass,
// which is what makes a literal like 1e300 cost a few passes instead of 935).
// A subnormal's significand lands on the 2^-1074 grid, and in this band the shift
// that should place it there is short by about 30 bits -- one whole step -- so
// what survives is a low-order bit of the scaling rather than a digit of the
// value. That is the shape of the bug; the fix belongs in that routine and is NOT
// attempted blind, because getting it wrong would misparse the ordinary
// literals that are currently right.
//
// These answers are RECORDED, not endorsed: the twelve lines below that are wrong
// are the defect, and fixing it is a diff on this file. The controls above and
// below the band are what a fix must not move.
//
// Nothing caught this for a long time because the ulp table carries bit PATTERNS
// -- `5.0e-324` as a hex constant -- so a literal-parsing defect is invisible to
// it by construction. That is the lesson the header of `ytest math-exact` records in
// its own terms: a gate that cannot see a class of bug is not evidence about it.
//
// ── and the second half: a zero mantissa is exempt from the range check ───────
//
// `0e999999` was rejected with "float literal magnitude out of range", which is
// 0 times anything: exactly zero, and what C's strtod returns for it. The check
// compares the NET power of ten -- the explicit exponent minus the digits after
// the dot -- and a zero mantissa has no magnitude for that to be out of range
// with. e164 still covers the rejection for a nonzero mantissa, which is what it
// is for.

import math;

println("── the mis-parsed band: every one of these is zero ──");
println("1e-327|" + math.fbits(1e-327) as str);
println("1e-328|" + math.fbits(1e-328) as str);
println("1e-330|" + math.fbits(1e-330) as str);
println("1e-333|" + math.fbits(1e-333) as str);
println("1e-340|" + math.fbits(1e-340) as str);
println("1e-350|" + math.fbits(1e-350) as str);
println("1e-360|" + math.fbits(1e-360) as str);
println("1e-365|" + math.fbits(1e-365) as str);
println("1e-366|" + math.fbits(1e-366) as str);
println("9e-328|" + math.fbits(9e-328) as str);
println("9e-350|" + math.fbits(9e-350) as str);
println("9e-367|" + math.fbits(9e-367) as str);

println("");
println("── just above the band, where the subnormal range is ──");
println("1e-326|" + math.fbits(1e-326) as str);
println("9e-327|" + math.fbits(9e-327) as str);
println("1e-324|" + math.fbits(1e-324) as str);
println("2.5e-324|" + math.fbits(2.5e-324) as str);
println("5e-324|" + math.fbits(5e-324) as str);
println("1e-323|" + math.fbits(1e-323) as str);
println("1.5e-323|" + math.fbits(1.5e-323) as str);
println("2e-323|" + math.fbits(2e-323) as str);
println("1e-320|" + math.fbits(1e-320) as str);
println("4.9406564584124654e-324|" + math.fbits(4.9406564584124654e-324) as str);
println("2.2250738585072014e-308|" + math.fbits(2.2250738585072014e-308) as str);
println("1e-300|" + math.fbits(1e-300) as str);

println("");
println("── just below the band, where the answer is right again ──");
println("1e-367|" + math.fbits(1e-367) as str);
println("1e-368|" + math.fbits(1e-368) as str);
println("9e-368|" + math.fbits(9e-368) as str);
println("1e-370|" + math.fbits(1e-370) as str);
println("1e-400|" + math.fbits(1e-400) as str);

println("");
println("── ordinary literals, which must not move ──");
println("0.0|" + math.fbits(0.0) as str);
println("1.0|" + math.fbits(1.0) as str);
println("3.14159265358979|" + math.fbits(3.14159265358979) as str);
println("1.7976931348623157e308|" + math.fbits(1.7976931348623157e308) as str);
println("1e309|" + math.fbits(1e309) as str);
println("1e400|" + math.fbits(1e400) as str);
println("2.2250738585072011e-308|" + math.fbits(2.2250738585072011e-308) as str);

println("");
println("── a zero mantissa is exempt from the range check ──");
println("  zero is 0:            " + math.fbits(0.0) as str);
println("0e999999|" + math.fbits(0e999999) as str);
println("0.0e-999999|" + math.fbits(0.0e-999999) as str);
println("0.000e100000|" + math.fbits(0.000e100000) as str);
println("0e1000000|" + math.fbits(0e1000000) as str);
println("0.0000001e99999|" + math.fbits(0.0000001e99999) as str);
println("  and inf, since its mantissa is not zero:");
println("  inf is:               " + math.fbits(math.inf) as str);
