// expect-error: gpu_map_kernel requires a callback returning its element type
def greater(x: f32) compute -> bool { x > 0.0f }
let _ = gpu_map_kernel(greater);
