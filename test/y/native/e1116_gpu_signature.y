// expect-error: gpu_map_kernel requires a callback returning its element type
def wrong(n: long) compute -> bool { n > 0 }
let b = gpu_map_kernel(wrong)
