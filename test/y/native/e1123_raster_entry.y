// expect-error: gpu_raster expects two named stage functions (vertex, fragment)
// expect-error: gpu_raster expects a function, got long
let n = 1
def paint(x: long) -> long { x }
let a = gpu_raster(paint)
let b = gpu_raster(n, paint)
