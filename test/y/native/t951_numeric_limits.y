import math;

let nz = math.neg_zero;
let nan = math.nan;
println(abs(math.LONG_MIN), " ", max(math.LONG_MIN, math.LONG_MAX), " ", min(math.LONG_MAX, math.LONG_MIN));
println(math.fbits(min(nz, 0.0)), " ", math.fbits(min(0.0, nz)));
println(math.fbits(max(nz, 0.0)), " ", math.fbits(max(0.0, nz)), " ", math.fbits(abs(nz)));
println(min(nan, 2.5), " ", min(2.5, nan), " ", max(nan, 3.5), " ", max(3.5, nan));
println(math.is_nan(min(nan, nan)), " ", math.is_nan(max(nan, nan)), " ", math.is_nan(abs(nan)));
println(math.fbits(clamp(nz, 0.0, 1.0)), " ", math.is_nan(clamp(nan, 0, 1)));
println(clamp(-math.inf, -1, nan), " ", clamp(math.inf, nan, 1), " ", abs(-math.inf) == math.inf);
