// expect-error: gpu_raster requires two top-level functions in this compilation unit
def paint(x: long) -> long { x }
def make(stage: (long) -> long) { gpu_raster(stage, paint) }
