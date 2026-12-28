import std.gpu

// X varies fastest. The logical 5 x 3 x 3 launch needs 2 x 2 x 2 groups.
// Inactive lanes still write their part of shared memory and synchronize.
def exchange(w: WorkItem, offset: i32, out: [i32]) compute -> void {
    let x = w.global_x()
    let y = w.global_y()
    let z = w.global_z()
    let lane = (w.local_z() * w.size_y() + w.local_y()) * w.size_x() + w.local_x()
    let group = (w.group_z() * 2 + w.group_y()) * 2 + w.group_x()
    let tile = w.shared_i32(12)
    let lanes = w.size_x() * w.size_y() * w.size_z()
    // Mutable scalar parameters are private to the lane, not the group.
    offset += (2 * lane) as i32
    tile[lane] = (group * 100 + lane) as i32
    w.barrier()
    let v = tile[lanes - 1 - lane]
    w.barrier()
    tile[lane] = (v + offset) as i32
    w.barrier()
    if x < 5 && y < 3 && z < 3 { out[(z * 3 + y) * 5 + x] = tile[lane] }
}

def bump(w: WorkItem, out: [i32]) compute -> void {
    let i = w.global_x()
    if i < len(out) { out[i] += 3 }
}

def test(d: gpu.Device) -> Result<void, gpu.Error> {
    defer d.close()
    let program = gpu_kernel(exchange, 3, 2, 2)
    let k = try gpu.kernel(program)
    if k.n_params != 2 || k.n_bufs != 1 || k.pc_bytes != 8 || !len(k.wgsl) { exit(1) }
    let b = try d.alloc_i32(45)
    defer b.free()
    let args = [gpu.i32_arg(17), gpu.buf_arg(b)]
    if d.is_cpu() {
        let shader = try gpu.kernel(program.raw)
        let invalid = try d.batch()
        for width in [0, 5] {
            let status = invalid.dispatch_3d(width, 3, 3, shader, args)
            if status.fold(() => 0, e => e.code) != -30 { exit(2) }
        }
    }
    let bt = try d.batch()
    try bt.dispatch_3d(5, 3, 3, k, args)
    bt.barrier()
    try bt.dispatch(45, try gpu.kernel(gpu_kernel(bump, 8, 1, 1)), [gpu.buf_arg(b)])
    if d.is_cpu() && (try b.read_i32())[0] != 0 { exit(3) }
    try (try bt.submit()).wait()
    let values = try b.read_i32()
    let grid = try values.view([3, 3, 5]) catch _ => { exit(4) }
    for z in 0..3 {
        for y in 0..3 {
            for x in 0..5 {
                let lane = (z % 2 * 2 + y % 2) * 3 + x % 3
                let group = (z / 2 * 2 + y / 2) * 2 + x / 3
                if grid[z][y][x] != group * 100 + 31 + lane { exit(5) }
            }
        }
    }
}

try {
    try test(gpu.cpu(1))
    try test(gpu.cpu(4))
    if gpu.available() { try test(try gpu.open(0)) }
} catch e => { eprintln(e.msg); exit(6) }
println("workgroups ok")
