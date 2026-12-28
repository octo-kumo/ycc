// flags: --gc=never
import std.gpu;

const side = 4;
def copy_tile(work: WorkItem, xs: [i32]) compute -> void {
    let tile = work.shared_i32(side * side);
    let i = work.local_x();
    tile[i] = xs[i];
    work.barrier();
    xs[i] = tile[i];
}
match gpu.kernel(gpu_kernel(copy_tile, side * 2, side, 1)) {
    { value } => println(value.local_x, " ", value.local_y, " ", value.local_z),
    { error } => println(error)
}

// Inline kernels must use the folded count on the host as well.
let _ = gpu_kernel(def(w: WorkItem, out: [i32]) compute -> void {
    let tile = w.shared_i32(side * side)
    let i = w.local_x()
    tile[i] = i as i32
    w.barrier()
    out[i] = tile[15 - i]
}, side * side, 1, 1)
