// expect-error: gpu_kernel requires a compute kernel with a leading WorkItem parameter
def bad(x: [f32]) -> void {
    println(len(x));
}

let k = gpu_kernel(bad);
println(len(k.raw));
