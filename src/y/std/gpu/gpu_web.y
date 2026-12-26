// std/gpu/gpu_web.y -- WebGPU compute backend for --target=web.
// Embeds gpu_web.js (matching std/ui/ui_web.y) so non-GPU web bundles pay zero cost.
import gpu_dl as dl;
import gpu_types as ty;

export { available, open, close, alloc_buf, upload_bytes, read_bytes, copy_buf, free_buf, pipeline, begin_batch, cmd_dispatch, submit_batch, discard, wait_fence, poll_fence };

embed SCRIPT from "gpu_web.js";

let HERE = dl.web();
let A: [long; 12] = [0; 12];
let R: [long; 4] = [0; 4];
let ready = 0;

def bytes_of(s: str) -> long { let t = s; let p: *long = ptr_from(ptr_addr(&t)); *p + 8 }

def sym(name: str) -> long {
    if !HERE { return 0; };
    let p: *byte = ptr_from(bytes_of(name));
    os_call("y_os_host_sym", p, len(name))
}

def call(h: long, n: long) -> long {
    if !HERE || h <= 0 { return -1; };
    os_call("y_os_host_call", h, &A[0], n)
}

def init() -> bool {
    if ready > 0 { return true; };
    if ready < 0 || !HERE { ready = -1; return false; };
    let run = sym("web.eval");
    if run == 0 { ready = -1; return false; };
    A[0] = bytes_of(SCRIPT);
    A[1] = len(SCRIPT);
    A[2] = ptr_addr(&R[0]);
    A[3] = 16;
    if call(run, 4) != 2 || (R[0] & 0xffff) != 0x6b6f { ready = -1; return false; };
    ready = 1;
    true
}

def available() -> bool { init() && call(sym("gpu.available"), 0) > 0 }

def open() -> Result<long, ty.Error> {
    if !init() { return { error: ty.err(-1, "WebGPU not available in this host") }; };
    let r = call(sym("gpu.open"), 0);
    if r <= 0 { return { error: ty.err(r, "WebGPU device request failed") }; };
    { value: r }
}

def close(dev: long) -> void {
    A[0] = dev;
    let _ = call(sym("gpu.close"), 1);
}

def alloc_buf(dev: long, nbytes: long) -> long {
    A[0] = dev; A[1] = nbytes;
    call(sym("gpu.alloc"), 2)
}

def upload_bytes(dev: long, id: long, data: [byte]) -> long {
    if len(data) == 0 { return 0; };
    A[0] = dev; A[1] = id; A[2] = ptr_addr(&data[0]); A[3] = len(data);
    call(sym("gpu.upload"), 4)
}

def read_bytes(dev: long, id: long, nbytes: long) -> Result<[byte], ty.Error> {
    let out: [byte] = [];
    for _ in 0..nbytes { out += 0 as byte; };
    if nbytes > 0 {
        A[0] = dev; A[1] = id; A[2] = ptr_addr(&out[0]); A[3] = nbytes;
        let rc = call(sym("gpu.read"), 4);
        if rc < 0 { return { error: ty.err(rc, "WebGPU readback failed") }; };
    };
    { value: out }
}

def copy_buf(dev: long, src_id: long, dst_id: long, nbytes: long) -> long {
    A[0] = dev; A[1] = src_id; A[2] = dst_id; A[3] = nbytes;
    call(sym("gpu.copy"), 4)
}

def free_buf(dev: long, id: long) -> void {
    A[0] = dev; A[1] = id;
    let _ = call(sym("gpu.free"), 2);
}

def pipeline(dev: long, k: ty.Kernel) -> long {
    A[0] = dev; A[1] = bytes_of(k.wgsl); A[2] = len(k.wgsl);
    A[3] = k.n_bufs; A[4] = k.pc_bytes;
    call(sym("gpu.pipeline"), 5)
}

def begin_batch(dev: long) -> long {
    A[0] = dev;
    call(sym("gpu.begin"), 1)
}

def cmd_dispatch(dev: long, cmd: long, pid: long, gx: long, gy: long, gz: long, bufs: [long], pc: [byte]) -> long {
    A[0] = dev; A[1] = cmd; A[2] = pid; A[3] = gx; A[4] = gy; A[5] = gz;
    A[6] = len(bufs);
    A[7] = if len(bufs) > 0 { ptr_addr(&bufs[0]) } else { 0 };
    A[8] = if len(pc) > 0 { ptr_addr(&pc[0]) } else { 0 };
    A[9] = len(pc);
    call(sym("gpu.dispatch"), 10)
}

def discard(dev: long, cmd: long) -> void {
    A[0] = dev; A[1] = cmd;
    let _ = call(sym("gpu.discard"), 2);
}

def submit_batch(dev: long, cmd: long) -> long {
    A[0] = dev; A[1] = cmd;
    call(sym("gpu.submit"), 2)
}

def wait_fence(dev: long, cmd: long) -> long {
    A[0] = dev; A[1] = cmd;
    call(sym("gpu.wait"), 2)
}

def poll_fence(dev: long, cmd: long) -> bool {
    A[0] = dev; A[1] = cmd;
    call(sym("gpu.poll"), 2) > 0
}
