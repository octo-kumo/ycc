// expect-error: gpu_reduce_kernel requires matching parameter types
def mix(x: f32, y: i32) compute -> f32 { x + (y as f32) }
let _ = gpu_reduce_kernel(mix);
