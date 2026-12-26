// expect-error: gpu_global_id takes no arguments
// expect-error: gpu_barrier takes no arguments
let _ = gpu_global_id(1);
gpu_barrier(2);
