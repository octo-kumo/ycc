import std.gpu;

def saxpy(a: f32, x: [f32], y: [f32]) compute -> void {
    let i = gpu_global_id();
    if (i < len(x)) {
        y[i] = a * x[i] + y[i];
    };
}

def clamp_abs(x: [f32], out: [f32]) compute -> void {
    let i = gpu_global_id();
    if (i < len(x) && x[i] != 0.0f) {
        out[i] = clamp(abs(x[i]), 1.0f, 5.0f);
    } else if (i < len(x)) {
        out[i] = 0.0f;
    };
}

def matmul_tiled(a: [f32], b: [f32], c: [f32], n: i32) compute -> void {
    let tx = gpu_local_id();
    let ty = gpu_local_id_y();
    let row = gpu_group_id_y() * 8 + ty;
    let col = gpu_group_id() * 8 + tx;
    let tile_a = gpu_shared_f32(64);
    let tile_b = gpu_shared_f32(64);
    let acc: f32 = 0.0f;
    let tiles = (n + 7) / 8;
    for t in 0..tiles {
        let ac = t * 8 + tx;
        let br = t * 8 + ty;
        tile_a[ty * 8 + tx] = if (row < n && ac < n) { a[row * n + ac] } else { 0.0f };
        tile_b[ty * 8 + tx] = if (br < n && col < n) { b[br * n + col] } else { 0.0f };
        gpu_barrier();
        if (len(tile_a) == 64) {
            for k in 0..8 {
                acc = acc + tile_a[ty * 8 + k] * tile_b[k * 8 + tx];
            };
        };
        gpu_barrier();
    };
    if (row < n && col < n) {
        c[row * n + col] = acc;
    };
}

def hist_add(data: [i32], bins: [i32]) compute -> void {
    let i = gpu_global_id();
    if (i < len(data)) {
        let b = data[i];
        if (b >= 0 && b < len(bins)) {
            atomic_add(bins, b, 1);
        };
    };
}

def map_fn(x: f32) compute -> f32 { x * 2.0f + 1.0f }
def filter_fn(x: f32) compute -> bool { x > 5.0f }
def add_fn(a: f32, b: f32) compute -> f32 { a + b }

def check_all() -> gpu.Error? {
    // 1. Decode SPIR-V + WGSL descriptors compiled lazily for compute kernels.
    let ks = try gpu.kernel(gpu_kernel(saxpy));
    let kc = try gpu.kernel(gpu_kernel(clamp_abs));
    let km = try gpu.kernel(gpu_kernel(matmul_tiled, 8, 8, 1));
    let kh = try gpu.kernel(gpu_kernel(hist_add));
    let kmap = try gpu.kernel(gpu_map_kernel(map_fn));
    let kflt = try gpu.kernel(gpu_filter_kernel(filter_fn));
    let kred = try gpu.kernel(gpu_reduce_kernel(add_fn));

    if len(ks.spirv) == 0 || len(ks.wgsl) == 0 || ks.n_bufs != 2 {
        return some({ code: -1, msg: "bad saxpy kernel desc" });
    };
    if km.local_x != 8 || km.local_y != 8 || km.n_bufs != 3 {
        return some({ code: -2, msg: "bad matmul kernel desc" });
    };
    if len(kmap.wgsl) == 0 || len(kflt.wgsl) == 0 || len(kred.wgsl) == 0 || len(kc.wgsl) == 0 {
        return some({ code: -3, msg: "missing wgsl output" });
    };
    println("kernels_ok=true");

    // 2. CPU backend API parity (always available).
    let cdev = gpu.cpu(2);
    let cbuf = try cdev.upload_f32([1.0f, 2.0f, 3.0f, 4.0f]);
    let cback = try cbuf.read_f32();
    let csum = cback[0] + cback[1] + cback[2] + cback[3];
    cbuf.free();
    cdev.close();
    println("cpu_ok=", cdev.is_cpu() && abs(csum - 10.0f) < 0.001f);

    // 3. Hardware-independent Vulkan check (runs on GPU or software Vulkan when present).
    let devs = gpu.devices();
    let ok = true;
    if len(devs) > 0 {
        let dev = try gpu.open(0);
        // SAXPY
        let n = 256;
        let xs: [f32] = [];
        let ys: [f32] = [];
        for i in 0..n { xs += (i as f32) * 0.5f; ys += 1.0f; };
        let bx = try dev.upload_f32(xs);
        let by = try dev.upload_f32(ys);
        let bt = try dev.batch();
        if let some(e) = bt.dispatch(n, ks, [gpu.f32_arg(2.0f), gpu.buf_arg(bx), gpu.buf_arg(by)]) { return some(e); };
        if let some(e) = (try bt.submit()).wait() { return some(e); };
        let out = try by.read_f32();
        for i in 0..n {
            if abs(out[i] - (2.0f * xs[i] + 1.0f)) > 0.001f { ok = false; };
        };
        bx.free(); by.free();

        // clamp + abs + short-circuit &&
        let cxs: [f32] = [-10.0f, -0.25f, 0.0f, 3.5f, 9.0f];
        let bcx = try dev.upload_f32(cxs);
        let bco = try dev.alloc_f32(len(cxs));
        let btc = try dev.batch();
        if let some(e) = btc.dispatch(len(cxs), kc, [gpu.buf_arg(bcx), gpu.buf_arg(bco)]) { return some(e); };
        if let some(e) = (try btc.submit()).wait() { return some(e); };
        let co = try bco.read_f32();
        let cexp: [f32] = [5.0f, 1.0f, 0.0f, 3.5f, 5.0f];
        for i in 0..len(cexp) {
            if abs(co[i] - cexp[i]) > 0.001f { ok = false; };
        };
        bcx.free(); bco.free();

        // Tiled MatMul (13x13, non-multiple of 8) with shared memory + len(shared) + short-circuit if + barrier
        let mn = 13;
        let ma: [f32] = []; let mb: [f32] = [];
        for i in 0..mn * mn {
            ma += ((i % 7) - 3) as f32 * 0.5f;
            mb += ((i % 5) - 2) as f32 * 0.25f;
        };
        let ba = try dev.upload_f32(ma);
        let bb = try dev.upload_f32(mb);
        let bc = try dev.alloc_f32(mn * mn);
        let bt2 = try dev.batch();
        if let some(e) = bt2.dispatch_2d(mn, mn, km, [gpu.buf_arg(ba), gpu.buf_arg(bb), gpu.buf_arg(bc), gpu.i32_arg(mn as i32)]) { return some(e); };
        if let some(e) = (try bt2.submit()).wait() { return some(e); };
        let mc = try bc.read_f32();
        for r in 0..mn {
            for c in 0..mn {
                let acc: f32 = 0.0f;
                for k in 0..mn { acc += ma[r * mn + k] * mb[k * mn + c]; };
                if abs(mc[r * mn + c] - acc) > 0.001f { ok = false; };
            };
        };
        ba.free(); bb.free(); bc.free();

        // Histogram (atomic_add)
        let hdata: [i32] = [];
        let hbins: [i32] = [0 as i32; 8];
        for i in 0..400 { hdata += (i % 8) as i32; };
        let bhd = try dev.upload_i32(hdata);
        let bhb = try dev.upload_i32(hbins);
        let bt3 = try dev.batch();
        if let some(e) = bt3.dispatch(400, kh, [gpu.buf_arg(bhd), gpu.buf_arg(bhb)]) { return some(e); };
        if let some(e) = (try bt3.submit()).wait() { return some(e); };
        let ho = try bhb.read_i32();
        for i in 0..8 { if ho[i] != 50 as i32 { ok = false; }; };
        bhd.free(); bhb.free();

        // Buffer pipeline: map -> filter -> sort -> reduce
        let bp = try dev.upload_f32([3.0f, 1.0f, 4.0f, 0.5f, 5.0f, 2.0f]);
        let bm = try bp.map_f32(kmap);
        let bf = try bm.filter_f32(kflt);
        let bs = try bf.sort_f32();
        let po = try bs.read_f32();
        let red = try bs.reduce_f32(0.0f, kred);
        if len(po) != 3 || abs(po[0] - 7.0f) > 0.001f || abs(po[2] - 11.0f) > 0.001f || abs(red - 27.0f) > 0.001f {
            ok = false;
        };
        bp.free(); bm.free(); bf.free(); bs.free();
        dev.close();
    };
    println("vk_ok=", ok);
    none
}

if let some(e) = check_all() {
    eprintln("gpu error: ", e.msg);
    exit(1);
} else {
    println("done");
};
