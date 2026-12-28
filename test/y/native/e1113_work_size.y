// expect-error: workgroup size exceeds 1024 lanes or 64 z lanes
def large(w: WorkItem) compute -> void {}
let a = gpu_kernel(large, 32, 64, 1)
