// W4/S5: the exact NaN rule.  Wasm may return any NaN from an operation, so
// the lowering picks x86's: quiet(dst) if dst was NaN, else quiet(src) if src
// was NaN, else x86's default NaN 0xFFF8000000000000.  math.fbits reads the
// bits back, so this is the rule itself, not "it is some NaN".
import math;

let nan = 0.0 / 0.0;
let inf = 1.0 / 0.0;
// 0xFFF8000000000000, x86's default NaN, as a signed long
let defnan: long = -2251799813685248;
// one quiet NaN with a distinctive payload, and one signalling
let qnan = math.bitsf(0x7FF8000000000001);
let snan = math.bitsf(0x7FF0000000000001);

// 0/0 takes the default NaN
println(math.fbits(nan) == defnan, "\n");
// sqrtsd of a negative takes it too (neither operand was NaN)
println(math.fbits(math.sqrt(-1.0)) == defnan, "\n");
// a signalling operand comes back quiet, with its payload kept
println(math.fbits(snan + 1.0) == 0x7FF8000000000001, "\n");
println(math.fbits(1.0 * snan) == 0x7FF8000000000001, "\n");
// dst's NaN wins over src's
println(math.fbits(qnan + snan) == 0x7FF8000000000001, "\n");
println(math.fbits(snan + qnan) == 0x7FF8000000000001, "\n");
println(math.fbits(qnan + qnan) == 0x7FF8000000000001, "\n");
// ... but only when the result really is NaN
println(math.fbits(inf - inf) == defnan, "\n");
println(math.fbits(0.0 * inf) == defnan, "\n");
println(math.fbits(inf / inf) == defnan, "\n");
// ordering: NaN is unordered in every direction
println(nan < 1.0, " ", nan <= 1.0, " ", nan > 1.0, " ", nan >= 1.0, " ", nan == nan, " ", nan != nan, "\n");
// The checked conversion must reject nonfinite and out-of-range values
// before the trapping trunc; the explicit cast rounds toward zero.
println(nan to long == none, "\n");
println(inf to long == none, "\n");
println(-inf to long == none, "\n");
println(1.0e308 to long == none, "\n");
println(3.99 as long, " ", -3.99 as long, "\n");
println(9223372036854774784.0 as long, "\n");
// cvtsi2sd, and the float back through the truncating cast
let n: long = 42;
let f = n as float;
println(f as long, " ", -f as long, "\n");
