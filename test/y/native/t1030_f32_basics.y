type Vec3 = packed { x: f32, y: f32, z: f32 };
if (sizeof(Vec3) != 12) { println("bad sizeof"); exit(1); };

let a: f32 = 1.5;
let b = 2.0f;
let c = 2.0 * a + b;
println(typeof(c), " ", f"{c:.2f}");

let d: float = 0.25;
let e = a + d;
println(typeof(e), " ", f"{e:.2f}");

let xs: [f32] = [1.0, 2.0, 3.0, 4.0];
xs += 5.0;
let sum: f32 = 0.0;
for x in xs { sum += x; };
println("sum=", f"{sum:.1f}", " len=", len(xs));

let v: Vec3 = { x: 1.5, y: -2.25, z: 3.0 };
println("v=", f"{v.x:.2f}", " ", f"{v.y:.2f}", " ", f"{v.z:.2f}");
println("sqrt=", f"{sqrtf(9.0):.1f}", " mod=", f"{7.5f % 2.0f:.1f}");
println("cmp=", (1.5f < 2.0f), " ", (2.0f == 2.0f), " ", (1.5f != 2.0f), " ", (2.0f >= 2.0f), " ", (1.0f <= 1.0f));
let n = 0.0f / 0.0f;
println("nan=", (n == n), " ", (n != n), " ", (n < 1.0f), " ", (n > 1.0f), " ", if (n) { 1 } else { 0 });
println("cast=", (3.7f as long), " ", (42 as f32 as long), " ", (1.5f as float == 1.5));
let ys: [f32] = [1.0, 2.0, 3.0, 4.0, 5.0];
println("eq=", xs == ys);
let pf: [f32] = [];
for i in 0..200 { pf += (i as f32); };
println("pf=", len(pf), " ", pf[199] as long);

// min/max/abs/clamp on f32 (also verify compute-compatibility)
def f32_ops(x: f32, y: f32) compute -> f32 {
    clamp(abs(x), min(x, y), max(x, y))
};
println("num=", f"{min(3.5f, -2.0f):.1f}", " ", f"{max(3.5f, -2.0f):.1f}", " ", f"{abs(-4.25f):.2f}", " ", f"{clamp(10.0f, 1.0f, 5.0f):.1f}", " ", f"{f32_ops(-3.0f, 5.0f):.1f}");
println("nan_mm=", f"{min(n, 2.0f):.1f}", " ", f"{max(2.0f, n):.1f}");

// join([f32], sep)
println("join=", join([1.5f, -2.25f, 3.0f], ","));

// Conversions: f32 <-> bigint, str -> f32, float/int -> f32
println("big=", (12.75f as bigint), " ", (12.0f to bigint)!, " ", (12.5f to bigint) == none);
println("frombig=", f"{123n as f32:.1f}", " ", f"{(16777216n to f32)!:.1f}", " ", (16777217n to f32) == none);
println("fromstr=", f"{("1.5" to f32)!:.1f}", " ", ("bad" to f32) == none, " ", ("10000000000000000000000000000000000000000" to f32) == none);
println("fromflt=", f"{(1.5 to f32)!:.1f}", " ", (1.1 to f32) == none);
println("fromint=", f"{(16777216 to f32)!:.1f}", " ", (16777217 to f32) == none, " ", f"{((16777216 as i32) to f32)!:.1f}", " ", ((16777217 as i32) to f32) == none);
