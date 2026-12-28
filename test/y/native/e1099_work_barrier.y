// expect-error: workgroup barrier must be unconditional or in a uniform range loop
// expect-error: an early return may skip a workgroup barrier
// expect-error: a loop containing a workgroup barrier needs uniform bounds
// expect-error: break and continue are not supported in kernels with workgroup barriers
def branch(w: WorkItem) compute -> void {
    if w.local_x() == 0 { w.barrier() }
}
def early(w: WorkItem) compute -> void {
    if w.global_x() > 10 { return; }
    w.barrier()
}
def divergent(w: WorkItem) compute -> void {
    let n = w.local_x()
    for i in 0..n { w.barrier() }
}
def skip(w: WorkItem) compute -> void {
    for i in 0..4 {
        if i == w.global_x() { continue }
        w.barrier()
    }
}
let _ = gpu_kernel(branch)
let _ = gpu_kernel(early)
let _ = gpu_kernel(divergent)
let _ = gpu_kernel(skip)
