// expect-error: min argument 1: expected float, got long; use 'as float' or 'to float'
// expect-error: max argument 2: expected float, got long
// expect-error: clamp argument 1: expected u64, got long
// expect-error: max argument 1: expected float, got u64
// expect-error: min argument 2: expected bigint, got float
// expect-error: abs argument 1: expected a number, got bool
// expect-error: clamp argument 2: expected a number, got str
// expect-error: let 'narrow': expected byte, got long
// expect-error: min takes exactly 2 arguments
// expect-error: abs takes exactly 1 argument
// expect-error: clamp takes exactly 3 arguments
// expect-error: 'max' needs a call to select a numeric type; use a typed function or import one from std.math
let n: long = 4;
let u = -1 as u64;
print(min(n, 1.5));
print(max(0.0, 9007199254740993));
print(clamp(-1, 0, u));
print(max(u, 0.0));
print(min(1n, 2.5));
print(abs(false));
print(clamp(0, "zero", 1));
let narrow: byte = min(1 as byte, 2 as byte);
min(1);
abs(0, 1);
clamp(0, 1);
let f = max;
