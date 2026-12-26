// flags: --gc=never
import std.gpu;

const side = 4;
def copy_tile(xs: [i32]) -> void {
    let tile = gpu_shared_i32(side * side);
    let i = gpu_local_id();
    tile[i] = xs[i];
    gpu_barrier();
    xs[i] = tile[i];
}
match gpu.kernel(gpu_kernel(copy_tile, side * 2, side, 1)) {
    { value } => println(value.local_x, " ", value.local_y, " ", value.local_z),
    { error } => println(error)
}
