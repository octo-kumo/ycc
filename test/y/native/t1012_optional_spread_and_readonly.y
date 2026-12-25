// Regression: BUG-050 (spread optional field wrapping) and BUG-055 (generic inference through readonly)
type Cfg = { a: long, b?: long };
let base = { a: 1 };
let c: Cfg = { ...base, b: 2 };
println(f"{c.a} {c.b ?? 0}");

def first_ro<T>(xs: readonly [T]) -> T { xs[0] }
let nums = [10, 20, 30];
println(first_ro(nums));
