// expect-error: gpu_filter_kernel requires a callback returning bool
def identity(x: f32) compute -> f32 { x }
let _ = gpu_filter_kernel(identity);
