// expect-error: gpu_kernel requires a function returning void
def square(work: WorkItem, n: long) compute -> long { n * n }
let _ = gpu_kernel(square)
