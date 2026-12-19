// expect-error: expected long, got float
// expect-error: undefined function 'isqrt'
import { min } from std.math;
print(min(1.5, 2.5));
print(isqrt(9));
