// The same square as grid.y, using f32 and 8 x 8 workgroups. Time
// dispatch through wait separately from buffer transfer and verification.
import std.gpu

def multiply(w: WorkItem, a: [f32], dst: [f32], n: i32) compute -> void {
    let row = w.global_y()
    let col = w.global_x()
    let y = w.local_y()
    let x = w.local_x()
    let slot = y * 8 + x
    let left = w.shared_f32(64)
    let right = w.shared_f32(64)
    let sum = 0.0f
    for tile in 0..((n + 7) / 8) {
        let kx = tile * 8 + x
        let ky = tile * 8 + y
        left[slot] = if row < n && kx < n { a[row * n + kx] } else { 0.0f }
        right[slot] = if ky < n && col < n { a[ky * n + col] } else { 0.0f }
        w.barrier()
        for k in 0..8 { sum += left[y * 8 + k] * right[k * 8 + x] }
        w.barrier()
    }
    if row < n && col < n { dst[row * n + col] = sum }
}

def sample(d: gpu.Device, name: str, kernel: gpu.Kernel, n: long) -> Result<void, gpu.Error> {
    let xs: [f32] = []
    for i in 0..(n * n) { xs += (i % 11) as f32 }
    let a = try d.upload_f32(xs)
    defer a.free()
    let dst = try d.alloc_f32(n * n)
    defer dst.free()
    let args = [gpu.buf_arg(a), gpu.buf_arg(dst), gpu.i32_arg(n as i32)]
    let start = clock_us()
    let batch = try d.batch()
    try batch.dispatch_2d(n, n, kernel, args)
    try (try batch.submit()).wait()
    let done = clock_us()
    let output = try dst.read_f32()
    let input = try xs.view([n, n]) catch _ => { exit(1) }
    let product = try output.view([n, n]) catch _ => { exit(2) }
    for y in 0..n {
        for x in 0..n {
            let want = 0.0f
            for k in 0..n { want += input[y][k] * input[k][x] }
            if !(abs(product[y][x] - want) <= 0.001f) { exit(3) }
        }
    }
    println(name, " ", n, " ", done - start)
}
def run(d: gpu.Device, name: str) -> Result<void, gpu.Error> {
    defer d.close()
    let kernel = try gpu.kernel(gpu_kernel(multiply, 8, 8, 1))
    for n in [1, 13, 93] { try sample(d, name, kernel, n) }
}

println("device side dispatch_us")
try {
    try run(gpu.cpu(1), "cpu1")
    try run(gpu.cpu(4), "cpu4")
    if gpu.available() { try run(try gpu.open(0), "gpu0") }
} catch e => { eprintln(e.msg); exit(4) }
