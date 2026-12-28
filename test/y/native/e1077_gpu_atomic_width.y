// expect-error: GPU atomics require i32 or u32 elements
def count(work: WorkItem, xs: [long]) compute -> void { atomic_add(xs, 0, 1); }
let _ = gpu_kernel(count);
