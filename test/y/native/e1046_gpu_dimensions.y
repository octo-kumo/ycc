// expect-error: workgroup size must be a constant integer
// expect-error: gpu_shared_u32 size must be a constant integer
def k() compute -> void {}
let width = len(argv());
let _ = gpu_kernel(k, width, 1, 1);
let _ = gpu_shared_u32(width);
