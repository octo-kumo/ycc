// Read the low lane without a widening conversion that might quiet a NaN.
def bits(x: f32) -> long {
    let xs: [f32; 1] = [x];
    let p: *u32 = ptr_from(ptr_addr(&xs[0]));
    *p as long
}
def from_bits(x: u32) -> f32 {
    let xs: [u32; 1] = [x];
    let p: *f32 = ptr_from(ptr_addr(&xs[0]));
    *p
}

let inf = 1.0f / 0.0f;
println(bits(inf - inf) == 0xffc00000);
println(bits(sqrtf(-1.0f)) == 0xffc00000);
let q = from_bits(0x7fc01234);
let s = from_bits(0x7f805678);
println(bits(q + s) == 0x7fc01234);
println(bits(s + q) == 0x7fc05678);
println(bits(1.0f * s) == 0x7fc05678);
println(bits(sqrtf(s)) == 0x7fc05678);
