import std.gpu;

def set_first(xs: [i32]) compute -> void {
    if gpu_global_id() == 0 { xs[0] = 42; };
}

def add(a: f32, b: f32) compute -> f32 { a + b }

def check_dispatch() -> gpu.Error? {
    let raw = gpu_kernel(set_first);
    let k = try gpu.kernel(raw);
    let bad = bytes(raw);
    bad[28] = 0; // zero local_x would divide by zero at dispatch
    if let { value: _ } = gpu.kernel(from_bytes(bad)) { exit(1); };
    bad = bytes(raw);
    bad[20] = 33; // more bindings than the shader's argument table
    if let { value: _ } = gpu.kernel(from_bytes(bad)) { exit(2); };
    if len(gpu.devices()) == 0 { return none; };
    let d = try gpu.open(0);
    defer d.close();
    let b = try d.upload_i32([7 as i32]);
    let args = [gpu.buf_arg(b)];
    let bt = try d.batch();
    if bt.dispatch(1, k, []) == none { exit(3); };
    if bt.dispatch(1, k, [gpu.i32_arg(7)]) == none { exit(4); };
    if bt.dispatch(-1, k, args) == none { exit(5); };
    if let some(e) = bt.dispatch(0, k, args) { return some(e); };
    let f = try bt.submit();
    if let some(e) = f.wait() { return some(e); };
    let unchanged = try b.read_i32();
    if unchanged[0] != 7 || bt.dispatch(1, k, args) == none { exit(6); };
    let invalid = try d.batch();
    if let some(e) = invalid.dispatch(1, k, args) { return some(e); };
    b.free();
    if let { value: _ } = invalid.submit() { exit(7); };
    let next = try d.batch();
    if next.dispatch(1, k, args) == none { exit(8); };
    let fresh = try d.upload_i32([9 as i32]);
    if let some(e) = next.dispatch(1, k, [gpu.buf_arg(fresh)]) { return some(e); };
    let done = try next.submit();
    let changed = try fresh.read_i32();
    if changed[0] != 42 || !done.poll() || done.wait() != none { exit(9); };
    let reduce = try gpu.kernel(gpu_reduce_kernel(add));
    let xs = try d.upload_f32([1.0f, 2.0f, 3.0f]);
    let one = try d.upload_f32([3.0f]);
    if (try xs.reduce_f32(5.0f, reduce)) != 11.0f { exit(10); };
    if (try one.reduce_f32(5.0f, reduce)) != 8.0f { exit(11); };
    none
}

if let some(e) = check_dispatch() { eprintln(e.msg); exit(12); };
println("dispatch ok");
