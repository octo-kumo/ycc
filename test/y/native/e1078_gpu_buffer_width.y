// expect-error: has unsupported type
def write_word(work: WorkItem, xs: [u16]) compute -> void { xs[0] = 1; }
let _ = gpu_kernel(write_word);
