// expect-error: gpu_map_kernel requires a callback with 1 parameter
def constant() compute -> f32 { 1.0f }
let _ = gpu_map_kernel(constant);
