import std.gpu;

def update(work: WorkItem, data: [i32], cursor: [i32]) compute -> void {
    if work.global_x() != 0 { return; }
    let n = 3;
    let count = 0;
    for j in 0..n {
        count++;
        n = 1;
    }
    let i = 0;
    while i < len(data) && data[i] != 0 { i++; }
    data[0] = (data[0] % 4 + work.size_x() + i + count + 0x1_ef + 0o10 + 0b10) as i32;
    data[atomic_add(cursor, 0, 1)] += 1;
}

def map_value(gid: f32) compute -> f32 {
    if gid < 0.0f { return -gid; }
    return gid + ((3 / 2) as f32)
}

def keep(x: f32) compute -> bool {
    if x > 2.0f { return true; }
    false
}

def combine(x: f32, y: f32) compute -> f32 { return x + y }

def check_shaders(dev: gpu.Device) -> Result<void, gpu.Error> {
    defer dev.close();
    let k = try gpu.kernel(gpu_kernel(update, 4, 1, 1));
    let m = try gpu.kernel(gpu_map_kernel(map_value));
    let f = try gpu.kernel(gpu_filter_kernel(keep));
    let r = try gpu.kernel(gpu_reduce_kernel(combine));
    if !k.wgsl || !m.wgsl || !f.wgsl || !r.wgsl { fail { code: -1, msg: "missing shader" }; }
    let data = try dev.upload_i32([-7, 5, 0, 0]);
    defer data.free();
    let cursor = try dev.upload_i32([1]);
    defer cursor.free();
    let batch = try dev.batch();
    try batch.dispatch(4, k, [gpu.buf_arg(data), gpu.buf_arg(cursor)]);
    try (try batch.submit()).wait();
    let got = try data.read_i32();
    let pos = try cursor.read_i32();
    if got[0] != 511 || got[1] != 6 || pos[0] != 2 { fail { code: -2, msg: "incorrect shader control flow" }; }
    let src = try dev.upload_f32([-3.0f, 1.0f, 4.0f]);
    defer src.free();
    let mapped = try src.map_f32(m);
    defer mapped.free();
    let kept = try mapped.filter_f32(f);
    defer kept.free();
    let total = try kept.reduce_f32(0.0f, r);
    if total != 8.0f { fail { code: -3, msg: "incorrect callback returns" }; }
}

try {
    try check_shaders(gpu.cpu(1))
    if gpu.available() { try check_shaders(try gpu.open(0)) }
} catch e => { eprintln(e.msg); exit(1) }
println("ok")
