import std.gpu;

def update(data: [i32], cursor: [i32]) compute -> void {
    if gpu_global_id() != 0 { return; }
    let n = 3;
    let count = 0;
    for j in 0..n {
        count++;
        n = 1;
    }
    let i = 0;
    while i < len(data) && data[i] != 0 { i++; }
    data[0] = (data[0] % 4 + gpu_group_size() + i + count + 0x1_ef + 0o10 + 0b10) as i32;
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

def check_shaders() -> gpu.Error? {
    let k = try gpu.kernel(gpu_kernel(update, 4, 1, 1));
    let m = try gpu.kernel(gpu_map_kernel(map_value));
    let f = try gpu.kernel(gpu_filter_kernel(keep));
    let r = try gpu.kernel(gpu_reduce_kernel(combine));
    if !k.wgsl || !m.wgsl || !f.wgsl || !r.wgsl { return some({ code: -1, msg: "missing shader" }); }
    if !len(gpu.devices()) { return none; }
    let dev = try gpu.open(0);
    defer dev.close();
    let data = try dev.upload_i32([-7, 5, 0, 0]);
    defer data.free();
    let cursor = try dev.upload_i32([1]);
    defer cursor.free();
    let batch = try dev.batch();
    if let some(e) = batch.dispatch(4, k, [gpu.buf_arg(data), gpu.buf_arg(cursor)]) { return some(e); }
    if let some(e) = (try batch.submit()).wait() { return some(e); }
    let got = try data.read_i32();
    let pos = try cursor.read_i32();
    if got[0] != 511 || got[1] != 6 || pos[0] != 2 { return some({ code: -2, msg: "incorrect shader control flow" }); }
    let src = try dev.upload_f32([-3.0f, 1.0f, 4.0f]);
    defer src.free();
    let mapped = try src.map_f32(m);
    defer mapped.free();
    let kept = try mapped.filter_f32(f);
    defer kept.free();
    let total = try kept.reduce_f32(0.0f, r);
    if total != 8.0f { return some({ code: -3, msg: "incorrect callback returns" }); }
    none
}

if let some(e) = check_shaders() { eprintln(e.msg); exit(1); }
println("ok")
