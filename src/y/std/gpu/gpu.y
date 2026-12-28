// std/gpu/gpu.y -- Explicit, zero-magic GPU compute for Y.
//
// Same `compute` (C) Y functions compile lazily to Vulkan SPIR-V (Linux/Windows),
// WebGPU WGSL (--target=web), and CPU workgroups scheduled by std.par.
//
// Example:
//   import std.gpu;
//   def saxpy(work: WorkItem, a: f32, x: [f32], y: [f32]) compute -> void {
//       let i = work.global_x();
//       if (i < len(x)) { y[i] = a * x[i] + y[i]; };
//   }
//   let dev = try gpu.open(0);
//   defer dev.close();
//   let bx = try dev.upload_f32(xs);
//   let by = try dev.upload_f32(ys);
//   let batch = try dev.batch();
//   let k = try gpu.kernel(gpu_kernel(saxpy));
//   try batch.dispatch(len(xs), k, [gpu.f32_arg(2.0f), gpu.buf_arg(bx), gpu.buf_arg(by)]);
//   try (try batch.submit()).wait();
//   let out = try by.read_f32();
import std.struct;
import gpu_dl as dl;
import gpu_types as ty;
import gpu_vk as vk;
import gpu_cpu as cpudev;
import gpu_web as webgpu;

export {
    Error, DeviceInfo, Program, Kernel, Arg, Device, Buf, Batch, Fence,
    devices, open, default, cpu, kernel, available,
    f32_arg, i32_arg, u32_arg, buf_arg,
    close, is_cpu, upload_f32, upload_i32, upload_u32, alloc_f32, alloc_i32, alloc_u32,
    read_f32, read_i32, read_u32, free, copy_to,
    batch, dispatch, dispatch_2d, dispatch_3d, barrier, submit, wait, poll,
    map_f32, filter_f32, reduce_f32, sort_f32,
    DEV_OTHER, DEV_INTEGRATED, DEV_DISCRETE, DEV_VIRTUAL, DEV_CPU,
};

type Error = ty.Error;
type DeviceInfo = ty.DeviceInfo;
type Program = ty.Program;
type Kernel = ty.Kernel;

const DEV_OTHER = ty.DEV_OTHER;
const DEV_INTEGRATED = ty.DEV_INTEGRATED;
const DEV_DISCRETE = ty.DEV_DISCRETE;
const DEV_VIRTUAL = ty.DEV_VIRTUAL;
const DEV_CPU = ty.DEV_CPU;

type Device = {
    is_cpu_dev: bool,
    is_web_dev: bool,
    info: DeviceInfo,
    vk_dev: vk.VkDev?,
    cpu_dev: cpudev.CpuDev?,
    web_pipes: {str => long},
    web_id: long,
    closed: bool,
};

type Buf = {
    dev: Device,
    n_elems: long,
    elem_bytes: long,
    elem_kind: long,
    vk_buf: vk.VkBuf?,
    cpu_buf: ty.HostArg?,
    web_id: long,
    freed: bool,
};

// Keep the buffer itself, not a snapshot of a handle that can be freed and reused.
type Arg = {
    kind: long,
    bits: long,
    buf: Buf?,
};

type Batch = {
    dev: Device,
    cmd: long,
    submitted: bool,
    buffers: [Buf],
    sets: [long],
    jobs: [cpudev.Job],
};

type Fence = {
    dev: Device,
    web_id: long,
    vk_fence: vk.VkFence?,
};

def web_info() -> DeviceInfo {
    {
        index: 0,
        name: "WebGPU",
        kind: DEV_DISCRETE,
        vram_mb: 0,
        max_group: 256,
        max_group_x: 256,
        max_group_y: 256,
        max_group_z: 64,
    }
}

/** True when a GPU runtime (Vulkan on native, WebGPU on web) is available. */
def available() -> bool {
    if dl.web() { webgpu.available() } else { vk.available() }
}

/** Enumerate available GPU (and software Vulkan) compute devices. */
def devices() -> [DeviceInfo] {
    if dl.web() {
        if webgpu.available() { [web_info()] } else { [] }
    } else {
        vk.devices()
    }
}

/** A compiled program includes its CPU entry. A serialized string carries only shaders. */
def kernel(program: Program | str) -> Result<Kernel, Error> {
    match program {
        str raw => ty.parse_kernel(raw),
        Program p => {
            let k = try ty.parse_kernel(p.raw)
            k.group = some(p.group)
            {value: k}
        }
    }
}

/** Open a specific GPU device by index (from `gpu.devices()`). */
def open(idx: long) -> Result<Device, Error> {
    if dl.web() {
        if idx != 0 { return { error: ty.err(-2, "WebGPU device index out of range") }; };
        let id = try webgpu.open();
        return { value: {
            is_cpu_dev: false,
            is_web_dev: true,
            info: web_info(),
            vk_dev: none,
            cpu_dev: none,
            web_pipes: {},
            web_id: id, closed: false,
        } };
    };
    let v = try vk.open(idx);
    { value: {
        is_cpu_dev: false,
        is_web_dev: false,
        info: v.info,
        vk_dev: some(v),
        cpu_dev: none,
        web_pipes: {},
        web_id: 0, closed: false,
    } }
}

/** Open the best hardware GPU. Returns `Err` if no hardware GPU is present (call `gpu.cpu()` explicitly). */
def default() -> Result<Device, Error> {
    if dl.web() {
        if !webgpu.available() {
            return { error: ty.err(-10, "no WebGPU adapter found; call gpu.cpu() explicitly to run on CPU") };
        };
        return open(0);
    };
    let idx = vk.default_index();
    if idx < 0 {
        return { error: ty.err(-10, "no hardware GPU found; call gpu.cpu() explicitly to run on CPU") };
    };
    open(idx)
}

/** Open a portable compute device. Zero selects the available CPU count. */
def cpu(threads: long = 0) -> Device {
    let c = cpudev.open(threads);
    {
        is_cpu_dev: true,
        is_web_dev: false,
        info: {
            index: -1,
            name: "CPU (" + c.threads as str + " threads)",
            kind: DEV_CPU,
            vram_mb: 0,
            max_group: 1024,
            max_group_x: 1024,
            max_group_y: 1024,
            max_group_z: 64,
        },
        vk_dev: none,
        cpu_dev: some(c),
        web_pipes: {},
        web_id: 0, closed: false,
    }
}

def (d: Device) is_cpu() -> bool { d.is_cpu_dev }

def (d: Device) close() -> void {
    if d.closed { return; };
    d.closed = true;
    if d.is_cpu_dev {
        if let some(c) = d.cpu_dev { cpudev.close(c); };
    } else if d.is_web_dev {
        webgpu.close(d.web_id);
    } else {
        if let some(v) = d.vk_dev { vk.close(v); };
    };
}

// ── Byte packing helpers for flat 4-byte GPU buffers ───────────────────────

def push_u32_le(out: [byte], v: long) -> void {
    out += v as byte;
    out += (v >> 8) as byte;
    out += (v >> 16) as byte;
    out += (v >> 24) as byte;
}

def push_u64_le(out: [byte], v: long) -> void {
    let b = struct.u64le(v);
    for i in 0..8 { out += b[i]; };
}

def f32_bits(x: f32) -> long {
    let tmp: [f32; 1] = [x];
    let p: *u32 = ptr_from(ptr_addr(&tmp[0]));
    *p as long
}

def bits_to_f32(bits: long) -> f32 {
    let tmp: [u32; 1] = [bits as u32];
    let p: *f32 = ptr_from(ptr_addr(&tmp[0]));
    *p
}

def f32_arg(v: f32) -> Arg { { kind: ty.PK_F32, bits: f32_bits(v), buf: none } }
def i32_arg(v: i32) -> Arg { { kind: ty.PK_I32, bits: v as long, buf: none } }
def u32_arg(v: u32) -> Arg { { kind: ty.PK_U32, bits: v as long, buf: none } }
def buf_arg(b: Buf) -> Arg { { kind: ty.PK_BUF_BASE + b.elem_kind, bits: 0, buf: some(b) } }

// ── Buffer allocation & transfer ───────────────────────────────────────────

def check_size(d: Device, n: long) -> Result<void, Error> {
    if d.closed { fail ty.err(-21, "device already closed"); };
    // Buffer lengths are signed i32 in both shader ABIs.
    if n < 0 || n > 0x7fffffff { fail ty.err(-22, "invalid GPU buffer length"); };
}

// A CPU-device buffer over host, which holds n 4-byte elements of elem_kind.
def cpu_buf(d: Device, n: long, elem_kind: long, host: ty.HostArg) -> Buf {
    { dev: d, n_elems: n, elem_bytes: 4, elem_kind: elem_kind, vk_buf: none, cpu_buf: some(host), web_id: 0, freed: false }
}

def alloc_raw(d: Device, n: long, elem_bytes: long, elem_kind: long) -> Result<Buf, Error> {
    try check_size(d, n);
    let nb = n * elem_bytes;
    if d.is_cpu_dev {
        { value: cpu_buf(d, n, elem_kind, cpudev.alloc(elem_kind, n)) }
    } else if d.is_web_dev {
        let wid = webgpu.alloc_buf(d.web_id, nb);
        if wid <= 0 { return { error: ty.err(-11, "WebGPU buffer allocation failed") }; };
        { value: { dev: d, n_elems: n, elem_bytes: elem_bytes, elem_kind: elem_kind, vk_buf: none, cpu_buf: none, web_id: wid, freed: false } }
    } else {
        let v = d.vk_dev!;
        let vb = try vk.alloc_buf(v, nb, true);
        { value: { dev: d, n_elems: n, elem_bytes: elem_bytes, elem_kind: elem_kind, vk_buf: some(vb), cpu_buf: none, web_id: 0, freed: false } }
    }
}

def upload_raw(d: Device, data: [byte], n: long, elem_bytes: long, elem_kind: long) -> Result<Buf, Error> {
    if d.is_web_dev {
        let wid = webgpu.alloc_buf(d.web_id, len(data));
        if wid <= 0 { return { error: ty.err(-11, "WebGPU buffer allocation failed") }; };
        if webgpu.upload_bytes(d.web_id, wid, data) < 0 {
            webgpu.free_buf(d.web_id, wid);
            return { error: ty.err(-12, "WebGPU buffer upload failed") };
        };
        { value: { dev: d, n_elems: n, elem_bytes: elem_bytes, elem_kind: elem_kind, vk_buf: none, cpu_buf: none, web_id: wid, freed: false } }
    } else {
        let v = d.vk_dev!;
        let vb = try vk.alloc_buf(v, len(data), false);
        vk.upload_bytes(vb, data);
        { value: { dev: d, n_elems: n, elem_bytes: elem_bytes, elem_kind: elem_kind, vk_buf: some(vb), cpu_buf: none, web_id: 0, freed: false } }
    }
}

def (d: Device) alloc_f32(n: long) -> Result<Buf, Error> { alloc_raw(d, n, 4, ty.PK_F32) }
def (d: Device) alloc_i32(n: long) -> Result<Buf, Error> { alloc_raw(d, n, 4, ty.PK_I32) }
def (d: Device) alloc_u32(n: long) -> Result<Buf, Error> { alloc_raw(d, n, 4, ty.PK_U32) }

def (d: Device) upload_f32(xs: [f32]) -> Result<Buf, Error> {
    try check_size(d, len(xs));
    if d.is_cpu_dev {
        let buf = cpudev.empty()
        buf.floats = xs[:]
        return { value: cpu_buf(d, len(xs), ty.PK_F32, buf) }
    }
    let raw: [byte] = [];
    for i in 0..len(xs) { push_u32_le(raw, f32_bits(xs[i])); };
    upload_raw(d, raw, len(xs), 4, ty.PK_F32)
}

def (d: Device) upload_i32(xs: [i32]) -> Result<Buf, Error> {
    try check_size(d, len(xs));
    if d.is_cpu_dev {
        let buf = cpudev.empty()
        buf.signed = xs[:]
        return { value: cpu_buf(d, len(xs), ty.PK_I32, buf) }
    }
    let raw: [byte] = [];
    for i in 0..len(xs) { push_u32_le(raw, xs[i] as long); };
    upload_raw(d, raw, len(xs), 4, ty.PK_I32)
}

def (d: Device) upload_u32(xs: [u32]) -> Result<Buf, Error> {
    try check_size(d, len(xs));
    if d.is_cpu_dev {
        let buf = cpudev.empty()
        buf.unsigned = xs[:]
        return { value: cpu_buf(d, len(xs), ty.PK_U32, buf) }
    }
    let raw: [byte] = [];
    for i in 0..len(xs) { push_u32_le(raw, xs[i] as long); };
    upload_raw(d, raw, len(xs), 4, ty.PK_U32)
}

def check_buf(b: Buf, d: Device, kind: long) -> Result<void, Error> {
    if b.freed { fail ty.err(-20, "buffer already freed"); };
    if b.dev.closed { fail ty.err(-21, "device already closed"); };
    if b.dev != d { fail ty.err(-23, "buffer belongs to a different device"); };
    if b.elem_kind != kind { fail ty.err(-24, "buffer element type mismatch"); };
}

def read_raw(b: Buf, kind: long) -> Result<[byte], Error> {
    try check_buf(b, b.dev, kind);
    if b.dev.is_web_dev {
        webgpu.read_bytes(b.dev.web_id, b.web_id, b.n_elems * b.elem_bytes)
    } else {
        vk.read_bytes(b.dev.vk_dev!, b.vk_buf!)
    }
}

def (b: Buf) read_f32() -> Result<[f32], Error> {
    if b.dev.is_cpu_dev {
        try check_buf(b, b.dev, ty.PK_F32)
        return {value: b.cpu_buf!.floats[:]}
    }
    let raw = try read_raw(b, ty.PK_F32);
    let out: [f32] = [];
    for i in 0..b.n_elems { out += bits_to_f32(struct.get_u32le(raw, i * 4)); };
    { value: out }
}

def (b: Buf) read_i32() -> Result<[i32], Error> {
    if b.dev.is_cpu_dev {
        try check_buf(b, b.dev, ty.PK_I32)
        return {value: b.cpu_buf!.signed[:]}
    }
    let raw = try read_raw(b, ty.PK_I32);
    let out: [i32] = [];
    for i in 0..b.n_elems { out += struct.get_u32le(raw, i * 4) as i32; };
    { value: out }
}

def (b: Buf) read_u32() -> Result<[u32], Error> {
    if b.dev.is_cpu_dev {
        try check_buf(b, b.dev, ty.PK_U32)
        return {value: b.cpu_buf!.unsigned[:]}
    }
    let raw = try read_raw(b, ty.PK_U32);
    let out: [u32] = [];
    for i in 0..b.n_elems { out += struct.get_u32le(raw, i * 4) as u32; };
    { value: out }
}

def (b: Buf) free() -> void {
    if b.freed { return; };
    b.freed = true;
    if b.dev.is_cpu_dev { b.cpu_buf = none; return; };
    if b.dev.closed { return; };
    if b.dev.is_web_dev {
        webgpu.free_buf(b.dev.web_id, b.web_id);
    } else {
        vk.free_buf(b.dev.vk_dev!, b.vk_buf!);
    };
}

def (b: Buf) copy_to(dst: Buf) -> Result<void, Error> {
    try check_buf(b, b.dev, b.elem_kind);
    try check_buf(dst, b.dev, b.elem_kind);
    let nbytes = min(b.n_elems * b.elem_bytes, dst.n_elems * dst.elem_bytes);
    if nbytes == 0 || b == dst { return; };
    if b.dev.is_cpu_dev {
        cpudev.copy(b.cpu_buf!, dst.cpu_buf!, min(b.n_elems, dst.n_elems));
    } else if b.dev.is_web_dev {
        let rc = webgpu.copy_buf(b.dev.web_id, b.web_id, dst.web_id, nbytes);
        if rc < 0 { fail ty.err(rc, "WebGPU buffer copy failed"); }
    } else {
        let bt = try b.dev.batch();
        vk.cmd_copy(bt.cmd, b.vk_buf!, dst.vk_buf!, nbytes);
        let f = try bt.submit();
        try f.wait();
    }
}

// ── Command batching & async fences ────────────────────────────────────────

def (d: Device) batch() -> Result<Batch, Error> {
    if d.closed { return { error: ty.err(-21, "device already closed") }; };
    let cmd = 0;
    if d.is_web_dev {
        cmd = webgpu.begin_batch(d.web_id);
        if cmd <= 0 { return { error: ty.err(cmd, "WebGPU begin_batch failed") }; };
    } else if !d.is_cpu_dev {
        cmd = try vk.begin_batch(d.vk_dev!);
    };
    { value: { dev: d, cmd: cmd, submitted: false, buffers: [], sets: [], jobs: [] } }
}

def check_batch(bt: Batch) -> Result<void, Error> {
    if bt.dev.closed { fail ty.err(-21, "device already closed"); };
    if bt.submitted { fail ty.err(-25, "batch already submitted"); };
    for b in bt.buffers {
        if b.freed { fail ty.err(-20, "batch references a freed buffer"); };
    };
}

def discard(bt: Batch) -> void {
    if bt.submitted || bt.dev.closed { return; };
    bt.submitted = true;
    if bt.dev.is_web_dev {
        webgpu.discard(bt.dev.web_id, bt.cmd);
    } else if !bt.dev.is_cpu_dev {
        vk.discard(bt.dev.vk_dev!, bt.cmd, bt.sets);
    };
}

def (bt: Batch) barrier() -> void {
    if !bt.dev.is_cpu_dev && !bt.dev.is_web_dev && check_batch(bt) is Ok<void> {
        vk.cmd_barrier(bt.cmd);
    };
}

def (bt: Batch) dispatch_3d(gx: long, gy: long, gz: long, k: Kernel, args: [Arg]) -> Result<void, Error> {
    try check_batch(bt);
    let info = bt.dev.info;
    if gx < 0 || gy < 0 || gz < 0 {
        fail ty.err(-26, "negative GPU dispatch extent");
    };
    if k.local_x <= 0 || k.local_y <= 0 || k.local_z <= 0 ||
       k.local_x > info.max_group_x || k.local_y > info.max_group_y || k.local_z > info.max_group_z ||
       k.local_x * k.local_y * k.local_z > info.max_group {
        fail ty.err(-27, "invalid GPU workgroup size");
    };
    if len(args) != k.n_params || len(k.param_kinds) != len(args) {
        fail ty.err(-28, "GPU kernel argument count mismatch");
    };
    let bufs: [long] = [];
    let pc: [byte] = [];
    // Match the shader ABI: buffer lengths and scalar bits in declaration order.
    for i in 0..len(args) {
        let a = args[i];
        if a.kind != k.param_kinds[i] {
            fail ty.err(-29, "GPU kernel argument type mismatch");
        };
        if a.kind >= ty.PK_BUF_BASE {
            let some(b) = a.buf else { fail ty.err(-29, "missing GPU buffer argument"); };
            try check_buf(b, bt.dev, a.kind - ty.PK_BUF_BASE);
            if bt.dev.is_web_dev { bufs += b.web_id; }
            else if bt.dev.is_cpu_dev { bufs += 0; }
            else { bufs += b.vk_buf!.handle; };
            push_u32_le(pc, b.n_elems);
        } else if a.kind == ty.PK_I64 || a.kind == ty.PK_F64 {
            while (len(pc) & 7) != 0 { pc += 0 as byte; };
            push_u64_le(pc, a.bits);
        } else {
            push_u32_le(pc, a.bits);
        };
    };
    if len(bufs) != k.n_bufs || len(pc) != k.pc_bytes {
        fail ty.err(-29, "invalid GPU argument layout");
    };
    if bt.dev.is_cpu_dev && k.group == none {
        fail ty.err(-30, "shader-only descriptor has no CPU workgroup entry")
    }
    if gx == 0 || gy == 0 || gz == 0 { return; };
    let ng_x = (gx - 1) / k.local_x + 1;
    let ng_y = (gy - 1) / k.local_y + 1;
    let ng_z = (gz - 1) / k.local_z + 1;
    if bt.dev.is_cpu_dev {
        let group = k.group!
        if max(ng_x, max(ng_y, ng_z)) > 65535 {
            fail ty.err(-27, "CPU dispatch exceeds workgroup count limit")
        }
        let inputs: [ty.HostArg] = []
        for a in args {
            if a.kind >= ty.PK_BUF_BASE { inputs += a.buf!.cpu_buf!; continue }
            let scalar = cpudev.empty()
            if a.kind == ty.PK_F32 { scalar.floats += bits_to_f32(a.bits) }
            else if a.kind == ty.PK_I32 { scalar.signed += a.bits as i32 }
            else if a.kind == ty.PK_U32 { scalar.unsigned += a.bits as u32 }
            else { fail ty.err(-29, "unsupported CPU scalar kind") }
            inputs += scalar
        }
        bt.jobs += {nx: ng_x, ny: ng_y, nz: ng_z, group, inputs}
    } else if bt.dev.is_web_dev {
        if max(ng_x, max(ng_y, ng_z)) > 65535 {
            fail ty.err(-27, "WebGPU dispatch exceeds workgroup count limit");
        };
        let pid = bt.dev.web_pipes[k.raw] ?? 0;
        if pid == 0 {
            if len(k.wgsl) == 0 { fail ty.err(-31, "kernel descriptor has no WGSL source"); };
            pid = webgpu.pipeline(bt.dev.web_id, k);
            if pid <= 0 { fail ty.err(-32, "WebGPU pipeline creation failed"); };
            bt.dev.web_pipes[k.raw] = pid;
        };
        let rc = webgpu.cmd_dispatch(bt.dev.web_id, bt.cmd, pid, ng_x, ng_y, ng_z, bufs, pc);
        if rc < 0 { fail ty.err(rc, "WebGPU dispatch failed"); };
    } else {
        let v = bt.dev.vk_dev!;
        let p = try vk.pipeline(v, k);
        try vk.cmd_dispatch(v, bt.cmd, p, ng_x, ng_y, ng_z, bufs, bt.sets, pc);
    };
    for a in args {
        if let some(b) = a.buf { bt.buffers += b; };
    };
}

def (bt: Batch) dispatch_2d(w: long, h: long, k: Kernel, args: [Arg]) -> Result<void, Error> {
    bt.dispatch_3d(w, h, 1, k, args)
}

def (bt: Batch) dispatch(n: long, k: Kernel, args: [Arg]) -> Result<void, Error> {
    bt.dispatch_3d(n, 1, 1, k, args)
}

def (bt: Batch) submit() -> Result<Fence, Error> {
    defer discard(bt);
    try check_batch(bt);
    let f: Fence = { dev: bt.dev, web_id: 0, vk_fence: none };
    if bt.dev.is_cpu_dev {
        cpudev.run(bt.dev.cpu_dev!, bt.jobs)
        bt.jobs = []
    } else if bt.dev.is_web_dev {
        let rc = webgpu.submit_batch(bt.dev.web_id, bt.cmd);
        if rc < 0 { return { error: ty.err(rc, "WebGPU submit failed") }; };
        f.web_id = bt.cmd;
    } else if !bt.dev.is_cpu_dev {
        let vf = try vk.submit_batch(bt.dev.vk_dev!, bt.cmd, bt.sets);
        f.vk_fence = some(vf);
    };
    bt.submitted = true;
    bt.buffers = [];
    { value: f }
}

def (f: Fence) wait() -> Result<void, Error> {
    if f.dev.closed { fail ty.err(-21, "device already closed"); };
    if f.dev.is_cpu_dev { return; }
    else if f.dev.is_web_dev {
        let rc = webgpu.wait_fence(f.dev.web_id, f.web_id);
        if rc < 0 { fail ty.err(rc, "WebGPU wait failed"); }
    } else {
        try vk.fence_wait(f.dev.vk_dev!, f.vk_fence!);
    }
}

def (f: Fence) poll() -> bool {
    if f.dev.closed { return false; };
    if f.dev.is_cpu_dev { true }
    else if f.dev.is_web_dev { webgpu.poll_fence(f.dev.web_id, f.web_id) }
    else { vk.fence_poll(f.dev.vk_dev!, f.vk_fence!) }
}

// ── Built-in GPU buffer pipelines (map / filter / reduce / sort) ───────────

def run_pass(b: Buf, k: Kernel, n: long, kind: long) -> Result<Buf, Error> {
    try check_buf(b, b.dev, ty.PK_F32);
    let out = try alloc_raw(b.dev, n, 4, kind);
    let keep = false;
    defer { if !keep { out.free(); }; };
    let bt = try b.dev.batch();
    defer discard(bt);
    try bt.dispatch(n, k, [buf_arg(b), buf_arg(out)]);
    let f = try bt.submit();
    try f.wait();
    keep = true;
    { value: out }
}

def (b: Buf) map_f32(k: Kernel) -> Result<Buf, Error> {
    run_pass(b, k, b.n_elems, ty.PK_F32)
}

def (b: Buf) filter_f32(k: Kernel) -> Result<Buf, Error> {
    let flags = try run_pass(b, k, b.n_elems, ty.PK_I32);
    defer flags.free();
    let src = try b.read_f32();
    let fl = try flags.read_i32();
    let kept: [f32] = [];
    for i in 0..len(src) {
        if fl[i] != 0 { kept += src[i]; };
    };
    b.dev.upload_f32(kept)
}

def (b: Buf) reduce_f32(init: f32, k: Kernel) -> Result<f32, Error> {
    try check_buf(b, b.dev, ty.PK_F32);
    if b.n_elems == 0 { return { value: init }; };
    let cur = b;
    defer { if cur != b { cur.free(); }; };
    while cur.n_elems > 1 {
        let nxt = try run_pass(cur, k, (cur.n_elems + 1) / 2, ty.PK_F32);
        if cur != b { cur.free(); };
        cur = nxt;
    };
    // The reduction shader combines adjacent pairs. Fold in the seed on the
    // left exactly once, including when the input consisted of a single item.
    let res = try cur.read_f32();
    let pair = try b.dev.upload_f32([init, res[0]]);
    defer pair.free();
    let seeded = try run_pass(pair, k, 1, ty.PK_F32);
    defer seeded.free();
    let result = try seeded.read_f32();
    { value: result[0] }
}

def msort_f32(a: [f32], tmp: [f32], lo: long, hi: long) -> void {
    let n = hi - lo;
    if n <= 1 { return; };
    let mid = lo + n / 2;
    self(a, tmp, lo, mid);
    self(a, tmp, mid, hi);
    let i = lo;
    let j = mid;
    let k = lo;
    while i < mid && j < hi {
        if a[i] <= a[j] { tmp[k] = a[i]; i++; } else { tmp[k] = a[j]; j++; };
        k++;
    };
    while i < mid { tmp[k] = a[i]; i++; k++; };
    while j < hi { tmp[k] = a[j]; j++; k++; };
    for m in lo..hi { a[m] = tmp[m]; };
}

def (b: Buf) sort_f32() -> Result<Buf, Error> {
    let xs = try b.read_f32();
    let n = len(xs);
    if n > 1 {
        let tmp = xs[:];
        msort_f32(xs, tmp, 0, n);
    };
    b.dev.upload_f32(xs)
}
