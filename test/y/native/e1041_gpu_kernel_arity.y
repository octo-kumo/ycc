// expect-error: gpu_kernel expects a compute function (or fn, lx, ly, lz)
def k(work: WorkItem) compute -> void {}
let _ = gpu_kernel(k, 8);
