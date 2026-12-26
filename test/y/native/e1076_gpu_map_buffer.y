// expect-error: gpu_map_kernel requires a numeric scalar element type
def first(data: [f32]) compute -> f32 { data[0] }
let _ = gpu_map_kernel(first);
