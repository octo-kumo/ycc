// expect-error: no overload of 'math.min' matches
// expect-error: undefined function 'isqrt'
import { min } from std.math;
let unsupported: (str, str) -> str = min;
print(isqrt(9));
