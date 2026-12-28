// expect-error: gpu_kernel requires a top-level compute function or lambda
def k(work: WorkItem) compute -> void {}
let f = k;
let _ = gpu_kernel(f);
