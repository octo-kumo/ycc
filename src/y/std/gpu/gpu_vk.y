// std/gpu/gpu_vk.y -- Real Vulkan 1.1+ compute backend loaded via gpu_dl.y.
import gpu_dl as dl;
import gpu_types as ty;

export {
    available, devices, default_index, open,
    VkDev, VkBuf, VkPipe, VkFence,
    close, alloc_buf, upload_bytes, read_bytes, free_buf,
    pipeline, begin_batch, cmd_dispatch, cmd_barrier, cmd_copy, submit_batch, discard,
    fence_wait, fence_poll,
};

// Vulkan constants (64-bit Linux / Windows ABI).
const VK_API_1_1 = 0x00401000;
const VK_ST_APP = 0;
const VK_ST_INST = 1;
const VK_ST_DEV_QUEUE = 2;
const VK_ST_DEV = 3;
const VK_ST_SUBMIT = 4;
const VK_ST_MEM_ALLOC = 5;
const VK_ST_FENCE = 8;
const VK_ST_BUFFER = 12;
const VK_ST_SHADER_MOD = 16;
const VK_ST_STAGE = 18;
const VK_ST_COMPUTE_PIPE = 29;
const VK_ST_PIPE_LAYOUT = 30;
const VK_ST_DESC_LAYOUT = 32;
const VK_ST_DESC_POOL = 33;
const VK_ST_DESC_ALLOC = 34;
const VK_ST_DESC_WRITE = 35;
const VK_ST_CMD_POOL = 39;
const VK_ST_CMD_ALLOC = 40;
const VK_ST_CMD_BEGIN = 42;
const VK_ST_MEM_BARRIER = 46;

const VK_QUEUE_COMPUTE = 2;
const VK_BUF_TRANSFER_SRC = 1;
const VK_BUF_TRANSFER_DST = 2;
const VK_BUF_STORAGE = 32;
const VK_MEM_HOST_VISIBLE = 2;
const VK_MEM_HOST_COHERENT = 4;
const VK_STAGE_COMPUTE = 0x20;
const VK_DESC_STORAGE_BUF = 7;
const VK_PIPELINE_BIND_COMPUTE = 1;
const VK_CMD_POOL_RESET = 2;
const VK_CMD_ONE_TIME = 1;
const VK_PIPE_STAGE_COMPUTE = 0x800;
const VK_PIPE_STAGE_TRANSFER = 0x1000;
const VK_PIPE_STAGE_HOST = 0x4000;
const VK_ACCESS_HOST_READ = 0x2000;
const VK_DESC_POOL_FREE_SET = 1;
const VK_ACCESS_SHADER_READ = 0x20;
const VK_ACCESS_SHADER_WRITE = 0x40;
const VK_ACCESS_TRANSFER_READ = 0x800;
const VK_ACCESS_TRANSFER_WRITE = 0x1000;
const VK_WHOLE_SIZE = -1;

// Function pointer table.
let vk_init = 0;
let g_inst = 0;
let f_CreateInstance = 0;
let f_DestroyInstance = 0;
let f_EnumPhys = 0;
let f_PhysProps = 0;
let f_PhysMemProps = 0;
let f_PhysQueueProps = 0;
let f_CreateDevice = 0;
let f_DestroyDevice = 0;
let f_GetQueue = 0;
let f_CreateBuf = 0;
let f_DestroyBuf = 0;
let f_BufMemReq = 0;
let f_AllocMem = 0;
let f_FreeMem = 0;
let f_BindBufMem = 0;
let f_MapMem = 0;
let f_UnmapMem = 0;
let f_CreateCmdPool = 0;
let f_DestroyCmdPool = 0;
let f_AllocCmdBufs = 0;
let f_FreeCmdBufs = 0;
let f_BeginCmd = 0;
let f_EndCmd = 0;
let f_CreateShader = 0;
let f_DestroyShader = 0;
let f_CreateDescLayout = 0;
let f_DestroyDescLayout = 0;
let f_CreatePipeLayout = 0;
let f_DestroyPipeLayout = 0;
let f_CreateComputePipes = 0;
let f_DestroyPipe = 0;
let f_CreateDescPool = 0;
let f_DestroyDescPool = 0;
let f_AllocDescSets = 0;
let f_FreeDescSets = 0;
let f_UpdateDescSets = 0;
let f_CmdBindPipe = 0;
let f_CmdBindDesc = 0;
let f_CmdPushConst = 0;
let f_CmdDispatch = 0;
let f_CmdBarrier = 0;
let f_CmdCopyBuf = 0;
let f_QueueSubmit = 0;
let f_CreateFence = 0;
let f_DestroyFence = 0;
let f_WaitFences = 0;
let f_FenceStatus = 0;
let f_DevWaitIdle = 0;

let A: [long; 16] = [0; 16];
let B: [long; 256] = [0; 256]; // scratch structs (2048 bytes, zeroed before use)

def zero(p: long, n: long) -> void {
    for i in 0..n { let b: *byte = ptr_from(p + i); *b = 0 as byte; };
}
def w32(p: long, off: long, v: long) -> void { let q: *u32 = ptr_from(p + off); *q = v as u32; }
def w64(p: long, off: long, v: long) -> void { let q: *long = ptr_from(p + off); *q = v; }
def r32(p: long, off: long) -> long { let q: *u32 = ptr_from(p + off); *q as long }
def r64(p: long, off: long) -> long { let q: *long = ptr_from(p + off); *q }
def r_cstr(p: long, max_len: long) -> str {
    let out: [byte] = [];
    for i in 0..max_len {
        let q: *byte = ptr_from(p + i);
        let c = *q as long;
        if c == 0 { break; };
        out += c as byte;
    };
    from_bytes(out)
}
def scratch() -> long { ptr_addr(&B[0]) }

def vk_sym(name: str) -> long {
    let lib = dl.windows() ? "vulkan-1.dll" : "libvulkan.so.1";
    dl.sym(lib, name)
}

def load_vk() -> bool {
    if vk_init > 0 { return true; };
    if vk_init < 0 { return false; };
    if !dl.ready() { vk_init = -1; return false; };
    f_CreateInstance = vk_sym("vkCreateInstance");
    if f_CreateInstance == 0 { vk_init = -1; return false; };
    f_DestroyInstance = vk_sym("vkDestroyInstance");
    f_EnumPhys = vk_sym("vkEnumeratePhysicalDevices");
    f_PhysProps = vk_sym("vkGetPhysicalDeviceProperties");
    f_PhysMemProps = vk_sym("vkGetPhysicalDeviceMemoryProperties");
    f_PhysQueueProps = vk_sym("vkGetPhysicalDeviceQueueFamilyProperties");
    f_CreateDevice = vk_sym("vkCreateDevice");
    f_DestroyDevice = vk_sym("vkDestroyDevice");
    f_GetQueue = vk_sym("vkGetDeviceQueue");
    f_CreateBuf = vk_sym("vkCreateBuffer");
    f_DestroyBuf = vk_sym("vkDestroyBuffer");
    f_BufMemReq = vk_sym("vkGetBufferMemoryRequirements");
    f_AllocMem = vk_sym("vkAllocateMemory");
    f_FreeMem = vk_sym("vkFreeMemory");
    f_BindBufMem = vk_sym("vkBindBufferMemory");
    f_MapMem = vk_sym("vkMapMemory");
    f_UnmapMem = vk_sym("vkUnmapMemory");
    f_CreateCmdPool = vk_sym("vkCreateCommandPool");
    f_DestroyCmdPool = vk_sym("vkDestroyCommandPool");
    f_AllocCmdBufs = vk_sym("vkAllocateCommandBuffers");
    f_FreeCmdBufs = vk_sym("vkFreeCommandBuffers");
    f_BeginCmd = vk_sym("vkBeginCommandBuffer");
    f_EndCmd = vk_sym("vkEndCommandBuffer");
    f_CreateShader = vk_sym("vkCreateShaderModule");
    f_DestroyShader = vk_sym("vkDestroyShaderModule");
    f_CreateDescLayout = vk_sym("vkCreateDescriptorSetLayout");
    f_DestroyDescLayout = vk_sym("vkDestroyDescriptorSetLayout");
    f_CreatePipeLayout = vk_sym("vkCreatePipelineLayout");
    f_DestroyPipeLayout = vk_sym("vkDestroyPipelineLayout");
    f_CreateComputePipes = vk_sym("vkCreateComputePipelines");
    f_DestroyPipe = vk_sym("vkDestroyPipeline");
    f_CreateDescPool = vk_sym("vkCreateDescriptorPool");
    f_DestroyDescPool = vk_sym("vkDestroyDescriptorPool");
    f_AllocDescSets = vk_sym("vkAllocateDescriptorSets");
    f_FreeDescSets = vk_sym("vkFreeDescriptorSets");
    f_UpdateDescSets = vk_sym("vkUpdateDescriptorSets");
    f_CmdBindPipe = vk_sym("vkCmdBindPipeline");
    f_CmdBindDesc = vk_sym("vkCmdBindDescriptorSets");
    f_CmdPushConst = vk_sym("vkCmdPushConstants");
    f_CmdDispatch = vk_sym("vkCmdDispatch");
    f_CmdBarrier = vk_sym("vkCmdPipelineBarrier");
    f_CmdCopyBuf = vk_sym("vkCmdCopyBuffer");
    f_QueueSubmit = vk_sym("vkQueueSubmit");
    f_CreateFence = vk_sym("vkCreateFence");
    f_DestroyFence = vk_sym("vkDestroyFence");
    f_WaitFences = vk_sym("vkWaitForFences");
    f_FenceStatus = vk_sym("vkGetFenceStatus");
    f_DevWaitIdle = vk_sym("vkDeviceWaitIdle");

    let s = scratch();
    zero(s, 128);
    // VkApplicationInfo at s+0 (48 bytes)
    w32(s, 0, VK_ST_APP);
    w64(s, 16, dl.cstr("y-gpu"));
    w32(s, 44, VK_API_1_1);
    // VkInstanceCreateInfo at s+64 (64 bytes)
    w32(s, 64, VK_ST_INST);
    w64(s, 64 + 24, s);
    let inst_out = s + 136;
    w64(inst_out, 0, 0);
    let r = dl.call3(f_CreateInstance, s + 64, 0, inst_out) & 0xffffffff;
    if r != 0 { vk_init = -1; return false; };
    g_inst = r64(inst_out, 0);
    vk_init = g_inst != 0 ? 1 : -1;
    vk_init > 0
}

def available() -> bool { load_vk() }

def list_phys() -> [long] {
    let out: [long] = [];
    if !load_vk() { return out; };
    let cnt: [long; 2] = [0; 2];
    let cp = ptr_addr(&cnt[0]);
    let _ = dl.call3(f_EnumPhys, g_inst, cp, 0);
    let n = r32(cp, 0);
    if n <= 0 { return out; };
    if n > 16 { n = 16; };
    let arr: [long; 16] = [0; 16];
    let ap = ptr_addr(&arr[0]);
    w32(cp, 0, n);
    let r = dl.call3(f_EnumPhys, g_inst, cp, ap) & 0xffffffff;
    if r != 0 && r != 5 { return out; };
    let got = r32(cp, 0);
    for i in 0..got { out += arr[i]; };
    out
}

def device_info(phys: long, i: long, pp: long) -> ty.DeviceInfo {
    let memp: [long; 80] = [0; 80];
    let mp = ptr_addr(&memp[0]);
    let _ = dl.call2(f_PhysProps, phys, pp);
    let _ = dl.call2(f_PhysMemProps, phys, mp);
    let nheaps = r32(mp, 260);
    let vram = 0;
    for h in 0..nheaps {
        let hsz = r64(mp, 264 + h * 16);
        let hfl = r32(mp, 264 + h * 16 + 8);
        if (hfl & 1) != 0 && hsz > vram { vram = hsz; };
    };
    if vram == 0 && nheaps > 0 { vram = r64(mp, 264); };
    {
        index: i, name: r_cstr(pp + 20, 256), kind: r32(pp, 16),
        vram_mb: vram / (1024 * 1024),
        max_group: r32(pp, 296 + 232),
        max_group_x: r32(pp, 296 + 236),
        max_group_y: r32(pp, 296 + 240),
        max_group_z: r32(pp, 296 + 244),
    }
}

def devices() -> [ty.DeviceInfo] {
    let out: [ty.DeviceInfo] = [];
    let phys = list_phys();
    let props: [long; 128] = [0; 128];
    for i in 0..len(phys) { out += device_info(phys[i], i, ptr_addr(&props[0])); };
    out
}

/** Return index of best hardware GPU (discrete > integrated > virtual), or -1 if none. */
def default_index() -> long {
    let ds = devices();
    let best = -1;
    let best_score = 0;
    for i in 0..len(ds) {
        let k = ds[i].kind;
        let sc = if k == ty.DEV_DISCRETE { 3 }
            else if k == ty.DEV_INTEGRATED { 2 }
            else if k == ty.DEV_VIRTUAL { 1 }
            else { 0 };
        if sc > best_score { best_score = sc; best = i; };
    };
    best
}

type VkPipe = {
    key: str,
    desc_layout: long,
    pipe_layout: long,
    shader: long,
    pipe: long,
    n_bufs: long,
    pc_bytes: long,
};

type VkDev = {
    phys: long,
    dev: long,
    queue: long,
    qfam: long,
    cmd_pool: long,
    desc_pool: long,
    info: ty.DeviceInfo,
    max_storage: long,
    max_push: long,
    max_bufs: long,
    max_x: long,
    max_y: long,
    max_z: long,
    pipes: [VkPipe],
    buffers: [VkBuf],
    pending: [VkFence],
    closed: bool,
};

type VkBuf = {
    handle: long,
    mem: long,
    mapped: long,
    byte_len: long,
    slot: long,
};

type VkFence = {
    handle: long,
    cmd: long,
    sets: [long],
    slot: long,
};

def find_mem_type(phys: long, type_bits: long, want_flags: long) -> long {
    let memp: [long; 80] = [0; 80];
    let mp = ptr_addr(&memp[0]);
    zero(mp, 528);
    let _ = dl.call2(f_PhysMemProps, phys, mp);
    let cnt = r32(mp, 0);
    for i in 0..cnt {
        if (type_bits & (1 << i)) != 0 {
            let flags = r32(mp, 4 + i * 8);
            if (flags & want_flags) == want_flags { return i; };
        };
    };
    -1
}

def open(idx: long) -> Result<VkDev, ty.Error> {
    if !load_vk() { return { error: ty.err(-1, "Vulkan library not available") }; };
    let phys_list = list_phys();
    if idx < 0 || idx >= len(phys_list) {
        return { error: ty.err(-2, "GPU device index out of range") };
    };
    let phys = phys_list[idx];
    let props: [long; 128] = [0; 128];
    let pp = ptr_addr(&props[0]);
    let info = device_info(phys, idx, pp);
    let limits = pp + 296;
    // Find a compute queue family.
    let qcnt: [long; 2] = [0; 2];
    let qcp = ptr_addr(&qcnt[0]);
    let _ = dl.call3(f_PhysQueueProps, phys, qcp, 0);
    let nq = r32(qcp, 0);
    if nq > 32 { nq = 32; };
    let qbuf: [long; 96] = [0; 96]; // 32 * 24 = 768 bytes
    let qp = ptr_addr(&qbuf[0]);
    w32(qcp, 0, nq);
    let _ = dl.call3(f_PhysQueueProps, phys, qcp, qp);
    let qfam = -1;
    for i in 0..nq {
        let fl = r32(qp, i * 24);
        if (fl & VK_QUEUE_COMPUTE) != 0 { qfam = i; break; };
    };
    if qfam < 0 { return { error: ty.err(-3, "selected Vulkan device has no compute queue") }; };

    let s = scratch();
    zero(s, 256);
    // Queue priority 1.0f at s+128
    w32(s, 128, 0x3f800000);
    // VkDeviceQueueCreateInfo at s+0 (40 bytes)
    w32(s, 0, VK_ST_DEV_QUEUE);
    w32(s, 20, qfam);
    w32(s, 24, 1);
    w64(s, 32, s + 128);
    // VkDeviceCreateInfo at s+48 (72 bytes)
    w32(s, 48, VK_ST_DEV);
    w32(s, 48 + 20, 1);
    w64(s, 48 + 24, s);
    w64(s, 144, 0);
    let r = dl.call4(f_CreateDevice, phys, s + 48, 0, s + 144) & 0xffffffff;
    if r != 0 { return { error: ty.err(r, "vkCreateDevice failed") }; };
    let dev = r64(s, 144);
    w64(s, 152, 0);
    let _ = dl.call4(f_GetQueue, dev, qfam, 0, s + 152);
    let queue = r64(s, 152);

    // Command pool.
    zero(s, 64);
    w32(s, 0, VK_ST_CMD_POOL);
    w32(s, 16, VK_CMD_POOL_RESET);
    w32(s, 20, qfam);
    let r2 = dl.call4(f_CreateCmdPool, dev, s, 0, s + 32) & 0xffffffff;
    if r2 != 0 {
        let _ = dl.call2(f_DestroyDevice, dev, 0);
        return { error: ty.err(r2, "vkCreateCommandPool failed") };
    };
    let cmd_pool = r64(s, 32);

    // Descriptor pool (generous for compute pipelines).
    zero(s, 96);
    w32(s, 0, VK_DESC_STORAGE_BUF);
    w32(s, 4, 2048);
    w32(s, 16, VK_ST_DESC_POOL);
    w32(s, 16 + 16, VK_DESC_POOL_FREE_SET);
    w32(s, 16 + 20, 512);
    w32(s, 16 + 24, 1);
    w64(s, 16 + 32, s);
    let r3 = dl.call4(f_CreateDescPool, dev, s + 16, 0, s + 64) & 0xffffffff;
    if r3 != 0 {
        let _ = dl.call3(f_DestroyCmdPool, dev, cmd_pool, 0);
        let _ = dl.call2(f_DestroyDevice, dev, 0);
        return { error: ty.err(r3, "vkCreateDescriptorPool failed") };
    };
    let desc_pool = r64(s, 64);
    { value: {
        phys: phys, dev: dev, queue: queue, qfam: qfam,
        cmd_pool: cmd_pool, desc_pool: desc_pool, info: info,
        max_storage: r32(limits, 28), max_push: r32(limits, 32),
        max_bufs: min(r32(limits, 76), r32(limits, 108)),
        max_x: r32(limits, 220), max_y: r32(limits, 224), max_z: r32(limits, 228),
        pipes: [], buffers: [], pending: [], closed: false,
    } }
}

def close(d: VkDev) -> void {
    if d.closed { return; };
    d.closed = true;
    let _ = dl.call1(f_DevWaitIdle, d.dev);
    while len(d.pending) > 0 { retire(d, d.pending[len(d.pending) - 1]); };
    while len(d.buffers) > 0 { free_buf(d, d.buffers[len(d.buffers) - 1]); };
    for i in 0..len(d.pipes) {
        let p = d.pipes[i];
        let _ = dl.call3(f_DestroyPipe, d.dev, p.pipe, 0);
        let _ = dl.call3(f_DestroyPipeLayout, d.dev, p.pipe_layout, 0);
        let _ = dl.call3(f_DestroyDescLayout, d.dev, p.desc_layout, 0);
        let _ = dl.call3(f_DestroyShader, d.dev, p.shader, 0);
    };
    let _ = dl.call3(f_DestroyDescPool, d.dev, d.desc_pool, 0);
    let _ = dl.call3(f_DestroyCmdPool, d.dev, d.cmd_pool, 0);
    let _ = dl.call2(f_DestroyDevice, d.dev, 0);
}

def alloc_buf(d: VkDev, byte_len: long, clear: bool) -> Result<VkBuf, ty.Error> {
    if byte_len > d.max_storage { return { error: ty.err(-5, "buffer exceeds Vulkan storage buffer range") }; };
    let sz = if byte_len < 4 { 4 } else { byte_len };
    let s = scratch();
    zero(s, 160);
    w32(s, 0, VK_ST_BUFFER);
    w64(s, 24, sz);
    w32(s, 32, VK_BUF_STORAGE | VK_BUF_TRANSFER_SRC | VK_BUF_TRANSFER_DST);
    w32(s, 36, 0);
    let r = dl.call4(f_CreateBuf, d.dev, s, 0, s + 64) & 0xffffffff;
    if r != 0 { return { error: ty.err(r, "vkCreateBuffer failed") }; };
    let buf = r64(s, 64);
    zero(s + 72, 32);
    let _ = dl.call3(f_BufMemReq, d.dev, buf, s + 72);
    let msz = r64(s, 72);
    let bits = r32(s, 72 + 16);
    let mt = find_mem_type(d.phys, bits, VK_MEM_HOST_VISIBLE | VK_MEM_HOST_COHERENT);
    if mt < 0 {
        let _ = dl.call3(f_DestroyBuf, d.dev, buf, 0);
        return { error: ty.err(-4, "no host-visible coherent Vulkan memory type") };
    };
    zero(s, 48);
    w32(s, 0, VK_ST_MEM_ALLOC);
    w64(s, 16, msz);
    w32(s, 24, mt);
    let r2 = dl.call4(f_AllocMem, d.dev, s, 0, s + 48) & 0xffffffff;
    if r2 != 0 {
        let _ = dl.call3(f_DestroyBuf, d.dev, buf, 0);
        return { error: ty.err(r2, "vkAllocateMemory failed") };
    };
    let mem = r64(s, 48);
    let r3 = dl.call4(f_BindBufMem, d.dev, buf, mem, 0) & 0xffffffff;
    if r3 != 0 {
        let _ = dl.call3(f_FreeMem, d.dev, mem, 0);
        let _ = dl.call3(f_DestroyBuf, d.dev, buf, 0);
        return { error: ty.err(r3, "vkBindBufferMemory failed") };
    };
    w64(s, 56, 0);
    A[0] = d.dev; A[1] = mem; A[2] = 0; A[3] = msz; A[4] = 0; A[5] = s + 56;
    let r4 = dl.call(f_MapMem, &A[0], 6) & 0xffffffff;
    if r4 != 0 {
        let _ = dl.call3(f_FreeMem, d.dev, mem, 0);
        let _ = dl.call3(f_DestroyBuf, d.dev, buf, 0);
        return { error: ty.err(r4, "vkMapMemory failed") };
    };
    let mapped = r64(s, 56);
    // Unlike WebGPU and CPU storage, newly allocated Vulkan memory is undefined.
    if clear { zero(mapped, byte_len); };
    let b: VkBuf = { handle: buf, mem: mem, mapped: mapped, byte_len: byte_len, slot: len(d.buffers) };
    d.buffers += b;
    { value: b }
}

def upload_bytes(b: VkBuf, src: [byte]) -> void {
    let n = len(src);
    if n > b.byte_len { n = b.byte_len; };
    for i in 0..n {
        let q: *byte = ptr_from(b.mapped + i);
        *q = src[i];
    };
}

def read_bytes(d: VkDev, b: VkBuf) -> Result<[byte], ty.Error> {
    if let some(e) = drain(d) { return { error: e }; };
    let out: [byte] = [];
    for i in 0..b.byte_len {
        let q: *byte = ptr_from(b.mapped + i);
        out += *q;
    };
    { value: out }
}

def cmd_copy(cmd: long, src: VkBuf, dst: VkBuf, nbytes: long) -> void {
    let s = scratch();
    w64(s, 0, 0); w64(s, 8, 0); w64(s, 16, nbytes);
    A[0] = cmd; A[1] = src.handle; A[2] = dst.handle; A[3] = 1; A[4] = s;
    let _ = dl.call(f_CmdCopyBuf, &A[0], 5);
}

def free_buf(d: VkDev, b: VkBuf) -> void {
    if b.handle == 0 || drain(d) != none { return; };
    let _ = dl.call2(f_UnmapMem, d.dev, b.mem);
    let _ = dl.call3(f_DestroyBuf, d.dev, b.handle, 0);
    let _ = dl.call3(f_FreeMem, d.dev, b.mem, 0);
    b.handle = 0;
    let last = d.buffers.pop()!;
    if b.slot < len(d.buffers) {
        d.buffers[b.slot] = last;
        last.slot = b.slot;
    };
}

def pipeline(d: VkDev, k: ty.Kernel) -> Result<VkPipe, ty.Error> {
    let key = k.raw;
    for i in 0..len(d.pipes) {
        if d.pipes[i].key == key { return { value: d.pipes[i] }; };
    };
    if len(k.spirv) < 20 || len(k.spirv) % 4 != 0 {
        return { error: ty.err(-6, "kernel descriptor has no valid SPIR-V") };
    };
    // The binding and descriptor write scratch arrays below hold 32 entries.
    if k.n_bufs > min(32, d.max_bufs) || k.pc_bytes > d.max_push {
        return { error: ty.err(-7, "kernel exceeds Vulkan binding or push constant limits") };
    };
    let nwords = len(k.spirv) / 4;
    let spv_u32: [u32] = [];
    for i in 0..nwords {
        let o = i * 4;
        let w = (k.spirv[o] as long) | ((k.spirv[o + 1] as long) << 8) | ((k.spirv[o + 2] as long) << 16) | ((k.spirv[o + 3] as long) << 24);
        spv_u32 += w as u32;
    };
    let s = scratch();
    zero(s, 256);
    w32(s, 0, VK_ST_SHADER_MOD);
    w64(s, 24, len(k.spirv));
    w64(s, 32, ptr_addr(&spv_u32[0]));
    let r = dl.call4(f_CreateShader, d.dev, s, 0, s + 48) & 0xffffffff;
    if r != 0 { return { error: ty.err(r, "vkCreateShaderModule failed") }; };
    let shader = r64(s, 48);

    // Descriptor set layout: k.n_bufs storage buffers at bindings 0..n_bufs-1.
    let nb = k.n_bufs;
    let bind_mem: [long; 96] = [0; 96]; // up to 32 bindings * 24 bytes
    let bp = ptr_addr(&bind_mem[0]);
    zero(bp, nb * 24);
    for i in 0..nb {
        w32(bp, i * 24 + 0, i);
        w32(bp, i * 24 + 4, VK_DESC_STORAGE_BUF);
        w32(bp, i * 24 + 8, 1);
        w32(bp, i * 24 + 12, VK_STAGE_COMPUTE);
    };
    zero(s, 96);
    w32(s, 0, VK_ST_DESC_LAYOUT);
    w32(s, 20, nb);
    w64(s, 24, bp);
    let r2 = dl.call4(f_CreateDescLayout, d.dev, s, 0, s + 40) & 0xffffffff;
    if r2 != 0 {
        let _ = dl.call3(f_DestroyShader, d.dev, shader, 0);
        return { error: ty.err(r2, "vkCreateDescriptorSetLayout failed") };
    };
    let dlayout = r64(s, 40);

    // Pipeline layout (with push constants if pc_bytes > 0).
    zero(s, 128);
    w64(s, 96, dlayout);
    let has_pc = k.pc_bytes > 0;
    if has_pc {
        w32(s, 80, VK_STAGE_COMPUTE);
        w32(s, 84, 0);
        w32(s, 88, (k.pc_bytes + 3) & -4);
    };
    w32(s, 0, VK_ST_PIPE_LAYOUT);
    w32(s, 20, 1);
    w64(s, 24, s + 96);
    w32(s, 32, has_pc ? 1 : 0);
    w64(s, 40, has_pc ? s + 80 : 0);
    let r3 = dl.call4(f_CreatePipeLayout, d.dev, s, 0, s + 64) & 0xffffffff;
    if r3 != 0 {
        let _ = dl.call3(f_DestroyDescLayout, d.dev, dlayout, 0);
        let _ = dl.call3(f_DestroyShader, d.dev, shader, 0);
        return { error: ty.err(r3, "vkCreatePipelineLayout failed") };
    };
    let playout = r64(s, 64);

    // Compute pipeline create info (96 bytes; stage at offset 24, layout at offset 72).
    zero(s, 128);
    w32(s, 0, VK_ST_COMPUTE_PIPE);
    w32(s, 24 + 0, VK_ST_STAGE);
    w32(s, 24 + 20, VK_STAGE_COMPUTE);
    w64(s, 24 + 24, shader);
    w64(s, 24 + 32, dl.cstr("main"));
    w64(s, 72, playout);
    A[0] = d.dev; A[1] = 0; A[2] = 1; A[3] = s; A[4] = 0; A[5] = s + 104;
    let r4 = dl.call(f_CreateComputePipes, &A[0], 6) & 0xffffffff;
    if r4 != 0 {
        let _ = dl.call3(f_DestroyPipeLayout, d.dev, playout, 0);
        let _ = dl.call3(f_DestroyDescLayout, d.dev, dlayout, 0);
        let _ = dl.call3(f_DestroyShader, d.dev, shader, 0);
        return { error: ty.err(r4, "vkCreateComputePipelines failed") };
    };
    let pipe = r64(s, 104);
    let vp: VkPipe = {
        key: key, desc_layout: dlayout, pipe_layout: playout,
        shader: shader, pipe: pipe, n_bufs: nb, pc_bytes: k.pc_bytes,
    };
    d.pipes += vp;
    { value: vp }
}

def begin_batch(d: VkDev) -> Result<long, ty.Error> {
    let s = scratch();
    zero(s, 96);
    w32(s, 0, VK_ST_CMD_ALLOC);
    w64(s, 16, d.cmd_pool);
    w32(s, 24, 0);
    w32(s, 28, 1);
    let r = dl.call3(f_AllocCmdBufs, d.dev, s, s + 40) & 0xffffffff;
    if r != 0 { return { error: ty.err(r, "vkAllocateCommandBuffers failed") }; };
    let cmd = r64(s, 40);
    zero(s, 40);
    w32(s, 0, VK_ST_CMD_BEGIN);
    w32(s, 16, VK_CMD_ONE_TIME);
    let r2 = dl.call2(f_BeginCmd, cmd, s) & 0xffffffff;
    if r2 != 0 {
        discard(d, cmd, []);
        return { error: ty.err(r2, "vkBeginCommandBuffer failed") };
    };
    { value: cmd }
}

def cmd_dispatch(d: VkDev, cmd: long, p: VkPipe, gx: long, gy: long, gz: long, bufs: [long], sets: [long], pc_data: [byte]) -> ty.Error? {
    if gx > d.max_x || gy > d.max_y || gz > d.max_z {
        return some(ty.err(-8, "Vulkan dispatch exceeds workgroup count limit"));
    };
    if len(bufs) != p.n_bufs || len(pc_data) != p.pc_bytes {
        return some(ty.err(-9, "Vulkan pipeline argument layout mismatch"));
    };
    // Allocate descriptor set.
    let s = scratch();
    zero(s, 96);
    w64(s, 48, p.desc_layout);
    w32(s, 0, VK_ST_DESC_ALLOC);
    w64(s, 16, d.desc_pool);
    w32(s, 24, 1);
    w64(s, 32, s + 48);
    let r = dl.call3(f_AllocDescSets, d.dev, s, s + 64) & 0xffffffff;
    // Resetting the shared pool invalidates other recording and pending batches.
    if r != 0 { return some(ty.err(r, "vkAllocateDescriptorSets failed")); };
    let dset = r64(s, 64);
    sets += dset;

    // Update descriptor set bindings.
    let nb = len(bufs);
    if nb > 0 {
        let binfo: [long; 96] = [0; 96];   // up to 32 * 24
        let writes: [long; 256] = [0; 256]; // up to 32 * 64
        let bip = ptr_addr(&binfo[0]);
        let wp = ptr_addr(&writes[0]);
        zero(bip, nb * 24);
        zero(wp, nb * 64);
        for i in 0..nb {
            w64(bip, i * 24 + 0, bufs[i]);
            w64(bip, i * 24 + 8, 0);
            w64(bip, i * 24 + 16, VK_WHOLE_SIZE);
            w32(wp, i * 64 + 0, VK_ST_DESC_WRITE);
            w64(wp, i * 64 + 16, dset);
            w32(wp, i * 64 + 24, i);
            w32(wp, i * 64 + 32, 1);
            w32(wp, i * 64 + 36, VK_DESC_STORAGE_BUF);
            w64(wp, i * 64 + 48, bip + i * 24);
        };
        A[0] = d.dev; A[1] = nb; A[2] = wp; A[3] = 0; A[4] = 0;
        let _ = dl.call(f_UpdateDescSets, &A[0], 5);
    };

    let _ = dl.call3(f_CmdBindPipe, cmd, VK_PIPELINE_BIND_COMPUTE, p.pipe);
    w64(s, 0, dset);
    A[0] = cmd; A[1] = VK_PIPELINE_BIND_COMPUTE; A[2] = p.pipe_layout;
    A[3] = 0; A[4] = 1; A[5] = s; A[6] = 0; A[7] = 0;
    let _ = dl.call(f_CmdBindDesc, &A[0], 8);
    if len(pc_data) > 0 && p.pc_bytes > 0 {
        let pc_sz = min((p.pc_bytes + 3) & -4, len(pc_data));
        A[0] = cmd; A[1] = p.pipe_layout; A[2] = VK_STAGE_COMPUTE;
        A[3] = 0; A[4] = pc_sz; A[5] = ptr_addr(&pc_data[0]);
        let _ = dl.call(f_CmdPushConst, &A[0], 6);
    };
    let _ = dl.call4(f_CmdDispatch, cmd, gx, gy, gz);
    none
}

def cmd_barrier(cmd: long) -> void {
    let s = scratch();
    zero(s, 32);
    w32(s, 0, VK_ST_MEM_BARRIER);
    w32(s, 16, VK_ACCESS_SHADER_WRITE | VK_ACCESS_TRANSFER_WRITE);
    w32(s, 20, VK_ACCESS_SHADER_READ | VK_ACCESS_SHADER_WRITE | VK_ACCESS_TRANSFER_READ | VK_ACCESS_TRANSFER_WRITE | VK_ACCESS_HOST_READ);
    A[0] = cmd; A[1] = VK_PIPE_STAGE_COMPUTE | VK_PIPE_STAGE_TRANSFER; A[2] = A[1] | VK_PIPE_STAGE_HOST;
    A[3] = 0; A[4] = 1; A[5] = s; A[6] = 0; A[7] = 0; A[8] = 0; A[9] = 0;
    let _ = dl.call(f_CmdBarrier, &A[0], 10);
}

def discard(d: VkDev, cmd: long, sets: [long]) -> void {
    let cp: [long; 1] = [cmd];
    let _ = dl.call4(f_FreeCmdBufs, d.dev, d.cmd_pool, 1, ptr_addr(&cp[0]));
    if len(sets) > 0 {
        let _ = dl.call4(f_FreeDescSets, d.dev, d.desc_pool, len(sets), ptr_addr(&sets[0]));
    };
}

def submit_batch(d: VkDev, cmd: long, sets: [long]) -> Result<VkFence, ty.Error> {
    // Make completed writes visible to host reads and subsequent batches.
    cmd_barrier(cmd);
    let r = dl.call1(f_EndCmd, cmd) & 0xffffffff;
    if r != 0 { return { error: ty.err(r, "vkEndCommandBuffer failed") }; };
    let s = scratch();
    zero(s, 128);
    w32(s, 0, VK_ST_FENCE);
    let r2 = dl.call4(f_CreateFence, d.dev, s, 0, s + 32) & 0xffffffff;
    if r2 != 0 { return { error: ty.err(r2, "vkCreateFence failed") }; };
    let fence = r64(s, 32);
    w64(s, 40, cmd);
    zero(s + 48, 72);
    w32(s, 48 + 0, VK_ST_SUBMIT);
    w32(s, 48 + 40, 1);
    w64(s, 48 + 48, s + 40);
    let r3 = dl.call4(f_QueueSubmit, d.queue, 1, s + 48, fence) & 0xffffffff;
    if r3 != 0 {
        let _ = dl.call3(f_DestroyFence, d.dev, fence, 0);
        return { error: ty.err(r3, "vkQueueSubmit failed") };
    };
    let f: VkFence = { handle: fence, cmd: cmd, sets: sets, slot: len(d.pending) };
    d.pending += f;
    { value: f }
}

def retire(d: VkDev, f: VkFence) -> void {
    let _ = dl.call3(f_DestroyFence, d.dev, f.handle, 0);
    discard(d, f.cmd, f.sets);
    f.handle = 0;
    let last = d.pending.pop()!;
    if f.slot < len(d.pending) {
        d.pending[f.slot] = last;
        last.slot = f.slot;
    };
}

def fence_wait(d: VkDev, f: VkFence) -> ty.Error? {
    if f.handle == 0 { return none; };
    let fp: [long; 1] = [f.handle];
    A[0] = d.dev; A[1] = 1; A[2] = ptr_addr(&fp[0]); A[3] = 1; A[4] = -1;
    let r = dl.call(f_WaitFences, &A[0], 5) & 0xffffffff;
    if r != 0 { return some(ty.err(r, "vkWaitForFences failed")); };
    retire(d, f);
    none
}

def fence_poll(d: VkDev, f: VkFence) -> bool {
    if f.handle == 0 { return true; };
    if (dl.call2(f_FenceStatus, d.dev, f.handle) & 0xffffffff) != 0 { return false; };
    retire(d, f);
    true
}

def drain(d: VkDev) -> ty.Error? {
    while len(d.pending) > 0 {
        if let some(e) = fence_wait(d, d.pending[len(d.pending) - 1]) { return some(e); };
    };
    none
}
