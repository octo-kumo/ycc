// expect-error: GPU SPIR-V lowering failed: gpu_kernel requires a function returning void
def square(n: long) compute -> long { n * n }
let _ = gpu_kernel(square)
