// expect-error: workgroup size must be a constant integer
// expect-error: shared_u32 size must be a constant integer
def k(work: WorkItem, width: long) compute -> void {
    let _ = work.shared_u32(width)
}
let width = len(argv())
let _ = gpu_kernel(k, width, 1, 1)
