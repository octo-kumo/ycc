import std.json;

// The two decimals straddle the same binary32 midpoint but round to
// the same binary64. The second must round up, not tie to even.
println(1.000000059604644775390625f == 1f, " ", 1.000000059604644775390626f > 1f);
println(8e-46f > 0f, " ", 7e-46f == 0f, " ", 1_2.5_0e1f == 125f);
let a: [f32] = [0f, 7f];
let p = &a[0];
*p = -(-1.5);
a[0] += 0.25;
let clipped: f32 = clamp(a[0], 0.0, 2.0);
println(clipped == 1.75f, " ", a[1] == 7f);
let chosen: f32 = if a[0] < 2f { 1.5 } else { 0.5 };
let boxed: f32? = some(1.5);
def identity<T>(v: T) -> T { v }
println(chosen == boxed!, " ", identity(sqrtf(2.25)) == chosen);
let wide: f32 = 9223372036854775808;
println(wide > 0f, " ", 1f + 9223372036854775808 == wide);

type Samples = { xs: [f32] };
let s: Samples = { xs: a };
match json.decode<Samples>(json.encode(s)) {
    { value } => println(value.xs == a),
    { error } => println(error)
}
for txt in ["1e50", "1e-50", "0.1"] {
    if let { value: doc } = json.parse(txt) {
        match json.decode<f32>(doc) {
            { value } => println(value == 0.1f),
            { error } => println(error.expected)
        }
    }
}
