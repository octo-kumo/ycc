import std.gpu;

def check_buffers() -> gpu.Error? {
    let d = gpu.cpu(1);
    let other = gpu.cpu(1);
    defer other.close();
    if let { value: _ } = d.alloc_i32(-1) { exit(1); };
    if let { value: _ } = d.alloc_i32(1 << 62) { exit(2); };
    let xs: [i32] = [-123, 456];
    let src = try d.upload_i32(xs);
    xs[0] = 0;
    let dst = try d.upload_i32([1 as i32, 2 as i32, 3 as i32]);
    let foreign = try other.alloc_i32(2);
    if src.copy_to(foreign) == none { exit(3); };
    if let some(e) = src.copy_to(dst) { return some(e); };
    let a = try dst.read_i32();
    if a[0] != -123 || a[1] != 456 || a[2] != 3 { exit(4); };
    if let { value: _ } = dst.read_f32() { exit(5); };
    src.free();
    src.free();
    if src.copy_to(dst) == none || dst.copy_to(src) == none { exit(6); };
    if let { value: _ } = src.read_i32() { exit(7); };
    let batch = try d.batch();
    let fence = try batch.submit();
    if !fence.poll() || fence.wait() != none { exit(8); };
    if let { value: _ } = batch.submit() { exit(9); };
    let pending = try d.batch();
    d.close();
    d.close();
    if let { value: _ } = pending.submit() { exit(10); };
    if let { value: _ } = d.alloc_i32(1) { exit(11); };
    if let { value: _ } = dst.read_i32() { exit(12); };
    dst.free();
    let untouched = try foreign.read_i32();
    if untouched[0] != 0 || untouched[1] != 0 { exit(13); };
    foreign.free();
    none
}

if let some(e) = check_buffers() { eprintln(e.msg); exit(14); };
println("buffers ok");
