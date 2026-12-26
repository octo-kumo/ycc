// expect-error: gpu_kernel requires a compute (C) function: 'bad'
def bad(x: [f32]) -> void {
    println(len(x));
}

let k = gpu_kernel(bad);
println(len(k));
