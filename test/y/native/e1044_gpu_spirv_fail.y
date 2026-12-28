// expect-error: shared_f32 size must be a constant integer in 1..16384
def k(work: WorkItem) compute -> void {
    let s = work.shared_f32(0);
    if (len(s) > 0) {};
}
let _ = gpu_kernel(k);
