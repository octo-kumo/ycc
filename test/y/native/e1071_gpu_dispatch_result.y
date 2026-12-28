// expect-error: gpu_kernel requires a function returning void
def scalar(work: WorkItem, x: f32) compute { x + 1.0f }
let _ = gpu_kernel(scalar);
