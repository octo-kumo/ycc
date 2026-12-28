// expect-error: GPU SPIR-V lowering failed: unsupported call in GPU kernel
def helper(a: long) compute -> long { a * 2 }
def kernel(w: WorkItem, dst: [i32]) compute -> void {
    dst[0] = helper(w.global_x()) as i32
}
let k = gpu_kernel(kernel)
