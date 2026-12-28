// expect-error: gpu_kernel requires a compute (C) function: 'plain'
def plain(x: long) -> long { println(x); x }
let k = gpu_map_kernel(plain)
