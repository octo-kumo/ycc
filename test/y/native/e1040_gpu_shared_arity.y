// expect-error: gpu_shared_f32 takes 1 constant integer size
def k() compute -> void {
    let _ = gpu_shared_f32();
}
