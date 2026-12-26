// expect-error: atomic_add needs an array of i32, u32, long or u64, got [f32]
let a: [f32] = [1.0f];
let _ = atomic_add(a, 0, 1.0f);
