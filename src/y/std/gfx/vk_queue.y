// One graphics queue per device, with two independently fenced batches.
// Every reference held by a command (including descriptor sets, upload
// ranges and retired objects) survives until its batch's fence signals.
import std.window;
import { Op, Error, invoke, checked, pair, create, destroy, MAX_SAMPLERS } from vk_api;
import { Wsi, wsi } from vk_api;

export {
    Driver, Batch, Surface, Image, Passes, Target, Program, Buffer, Range, empty, init_batches,
    shutdown, allocate, buffer, free_buffer, retire, retire_buffer, begin, end_pass,
    submit, finish, reserve, barrier, transition, COLOR, DEPTH, READ, SRC, DST, PRESENT
};

const MAX_OPS = 512;
const ARENA = 4194304;
const MAX_ARENA = 16777216;
const MAX_RETIRED = 33554432;

type Buffer = { handle: long, memory: long, mapped: long, size: long };
type Range = { handle: long, offset: long, address: long };
type Image = { handle: long, memory: long, view: long, layout: long, aspect: long };
type Passes = { format: long, usage: long, load: long, clear: long };
type Target = { w: long, h: long, rgba: Image, z: Image, passes: Passes, framebuffer: long, linear: bool };
type Program = {
    vs: long, fs: long, inputs: [long], depth: bool, blend: bool, write_depth: bool,
    bias_bits: long, depth_equal: bool, cull_back: bool,
    vectors: long, samplers: long, bindings: long, layout: long, variants: { long => long }
};
type Mesh = { storage: Buffer, offset: long, count: long };
type Surface = {
    win: window.Window, surface: long, swap: long, w: long, h: long,
    requested_sync: bool, synchronized: bool, images: [long], complete: [long]
};
type Disposal = { op: Op, handle: long };
type Batch = {
    pool: long, cmd: long, fence: long, descriptors: long, acquired: long,
    pending: bool, ops: long, pass: long, arena: Buffer, offset: long,
    deferred: [Disposal], bytes: long
};
type Driver = {
    instance: long, physical: long, device: long, family: long, queue: long,
    adapter: long, vendor: str, device_id: long, driver_version: str,
    driver: str, version: str, software: bool, max_size: long, max_attributes: long, max_textures: long,
    max_index: long, max_allocations: long, allocated: long,
    memory_types: [long], depth_format: long, rgba8: Passes, rgba32f: Passes, nearest: long, linear: long,
    batches: [Batch], turn: long, active: bool, lost: bool, closing: bool,
    serial: long, targets: { long => Target }, meshes: { long => Mesh }, streams: { long => Buffer },
    programs: { long => Program }, surfaces: [Surface]
};

def empty() -> Buffer { { handle: 0, memory: 0, mapped: 0, size: 0 } }

// Host writes are published by queue submission. Readbacks additionally
// record a TRANSFER_WRITE -> HOST_READ barrier before the fence.
def allocate(d: Driver, handle: long, image: bool, mapped: bool, cached = false) -> Result<long, Error> {
    // maxMemoryAllocationCount is a validity requirement, not just a hint.
    if d.allocated >= d.max_allocations {
        fail { code: "vulkan", message: "Vulkan device memory allocation count exhausted" }
    }
    let req: [long; 3] = [0; 3];
    invoke(image ? Op.GetImageMemoryRequirements : Op.GetBufferMemoryRequirements, d.device, handle, ptr_addr(&req[0]));
    let required = mapped ? 6 : 1; // HOST_VISIBLE | HOST_COHERENT, or DEVICE_LOCAL
    let index = -1;
    for i in 0..len(d.memory_types) {
        let flags = d.memory_types[i];
        if !(req[2] & (1 << i)) || (flags & required) != required { continue }
        if index < 0 { index = i; }
        if !mapped || (cached ? (flags & 8) != 0 : (flags & 1) == 0) { index = i; break }
    }
    if index < 0 { fail { code: "unsupported", message: "no compatible Vulkan memory type" } }
    let info: [long; 4] = [5, 0, req[0], index];
    let memory = try create(Op.AllocateMemory, d.device, ptr_addr(&info[0]));
    let r = invoke(image ? Op.BindImageMemory : Op.BindBufferMemory, d.device, handle, memory, 0);
    if r { destroy(Op.FreeMemory, d.device, memory); try checked(r, "bind Vulkan memory"); }
    d.allocated++;
    memory
}

def buffer(d: Driver, size: long, usage: long, mapped = false, cached = false) -> Result<Buffer, Error> {
    let info: [long; 7] = [12, 0, 0, size, usage, 0, 0];
    let handle = try create(Op.CreateBuffer, d.device, ptr_addr(&info[0]));
    let memory = try allocate(d, handle, false, mapped, cached) catch e => {
        destroy(Op.DestroyBuffer, d.device, handle);
        fail e
    };
    let address: [long; 1] = [0];
    if mapped {
        let r = invoke(Op.MapMemory, d.device, memory, 0, size, 0, ptr_addr(&address[0]));
        if r {
            destroy(Op.DestroyBuffer, d.device, handle);
            destroy(Op.FreeMemory, d.device, memory);
            d.allocated--;
            try checked(r, "vkMapMemory");
        }
    }
    { handle, memory, mapped: address[0], size }
}

def free_buffer(d: Driver, b: Buffer) -> void {
    if b.mapped { invoke(Op.UnmapMemory, d.device, b.memory); }
    destroy(Op.DestroyBuffer, d.device, b.handle);
    destroy(Op.FreeMemory, d.device, b.memory);
    if b.memory { d.allocated--; }
}

// Queue order means a single fence, that of the last possible use, suffices.
// Release between batches must attach to the previous submission, not the
// batch whose (possibly already signaled) fence we're about to recycle.
def retire(d: Driver, op: Op, handle: long, bytes = 0) -> void {
    if !handle { return; }
    if !d.closing {
        let b = d.batches[d.active ? d.turn : 1 - d.turn];
        if d.active || b.pending {
            b.deferred += { op, handle };
            b.bytes += bytes;
            return;
        }
    }
    destroy(op, d.device, handle);
    if op == Op.FreeMemory { d.allocated--; }
}

def retire_buffer(d: Driver, b: Buffer) -> void {
    if b.mapped { invoke(Op.UnmapMemory, d.device, b.memory); }
    retire(d, Op.DestroyBuffer, b.handle, b.size);
    retire(d, Op.FreeMemory, b.memory);
}

def collect(d: Driver, b: Batch) -> void {
    for item in b.deferred {
        destroy(item.op, d.device, item.handle);
        if item.op == Op.FreeMemory { d.allocated--; }
    }
    if len(b.deferred) { b.deferred = []; }
    b.bytes = 0;
}

def init_batches(d: Driver, windowed: bool) -> Result<void, Error> {
    for i in 0..2 {
        let b: Batch = {
            pool: 0, cmd: 0, fence: 0, descriptors: 0, acquired: 0, pending: false, ops: 0,
            pass: 0, arena: empty(), offset: 0, deferred: [], bytes: 0
        };
        d.batches += b;
        let pool: [long; 3] = [39, 0, pair(1, d.family)]; // transient
        b.pool = try create(Op.CreateCommandPool, d.device, ptr_addr(&pool[0]));
        let cmd: [long; 1] = [0];
        let allocation: [long; 4] = [40, 0, b.pool, pair(0, 1)];
        try checked(invoke(Op.AllocateCommandBuffers, d.device, ptr_addr(&allocation[0]), ptr_addr(&cmd[0])), "vkAllocateCommandBuffers");
        b.cmd = cmd[0];
        let fence: [long; 3] = [8, 0, 0];
        b.fence = try create(Op.CreateFence, d.device, ptr_addr(&fence[0]));
        if windowed {
            let semaphore: [long; 3] = [9, 0, 0];
            let out: [long; 1] = [0];
            try checked(wsi(Wsi.CreateSemaphore, d.device, ptr_addr(&semaphore[0]), 0, ptr_addr(&out[0])), "vkCreateSemaphore");
            b.acquired = out[0];
        }
        let sizes: [long; 2] = [pair(6, MAX_OPS), pair(1, MAX_OPS * MAX_SAMPLERS)];
        let descriptors: [long; 5] = [33, 0, pair(0, MAX_OPS), 2, ptr_addr(&sizes[0])];
        b.descriptors = try create(Op.CreateDescriptorPool, d.device, ptr_addr(&descriptors[0]));
        b.arena = try buffer(d, ARENA, 0x11, true); // TRANSFER_SRC | UNIFORM_BUFFER
    }
}

// Caller has idled the device. Discard a partially recorded last batch too.
def shutdown(d: Driver) -> void {
    for b in d.batches {
        destroy(Op.DestroyCommandPool, d.device, b.pool);
        destroy(Op.DestroyDescriptorPool, d.device, b.descriptors);
        destroy(Op.DestroyFence, d.device, b.fence);
        if b.acquired { wsi(Wsi.DestroySemaphore, d.device, b.acquired, 0); }
        collect(d, b);
        free_buffer(d, b.arena);
    }
    d.batches = [];
}

// A failed recording/submission is terminal: the tracked image layouts no
// longer necessarily match those on the device. Never reuse its resources.
def queue_result(d: Driver, result: long, action: str) -> Result<void, Error> {
    if result { d.lost = true; try checked(result, action); }
}

def end_pass(b: Batch) -> void {
    if b.pass { invoke(Op.CmdEndRenderPass, b.cmd); b.pass = 0; }
}

def submit(d: Driver, signal = 0) -> Result<void, Error> {
    let b = d.batches[d.turn];
    end_pass(b);
    try queue_result(d, invoke(Op.EndCommandBuffer, b.cmd), "vkEndCommandBuffer");
    let cmd: [long; 1] = [b.cmd];
    let wait: [long; 1] = [b.acquired];
    let stage: [long; 1] = [0x1000]; // TRANSFER, the first use of a swapchain image
    let done: [long; 1] = [signal];
    let count = signal ? 1 : 0;
    let info: [long; 9] = [4, 0, count, ptr_addr(&wait[0]), ptr_addr(&stage[0]), 1, ptr_addr(&cmd[0]), count, ptr_addr(&done[0])];
    try queue_result(d, invoke(Op.QueueSubmit, d.queue, 1, ptr_addr(&info[0]), b.fence), "vkQueueSubmit");
    b.pending = true;
    d.active = false;
    d.turn = 1 - d.turn;
}

def finish(d: Driver, b: Batch) -> Result<void, Error> {
    if !b.pending { return; }
    let fence: [long; 1] = [b.fence];
    try queue_result(d, invoke(Op.WaitForFences, d.device, 1, ptr_addr(&fence[0]), 1, -1), "vkWaitForFences");
    try queue_result(d, invoke(Op.ResetFences, d.device, 1, ptr_addr(&fence[0])), "vkResetFences");
    b.pending = false;
    collect(d, b);
}

def begin(d: Driver, size = 0) -> Result<Batch, Error> {
    if d.lost { fail { code: "lost", message: "Vulkan queue lost" } }
    // A target or a staged buffer can need two allocations. Reclaim closed
    // resources first if a device is running up against its allocation cap.
    if d.allocated + 2 > d.max_allocations {
        if d.active && d.batches[d.turn].bytes { try submit(d); }
        for slot in d.batches {
            if slot.pending && slot.bytes { try finish(d, slot); }
        }
    }
    if d.active {
        let prev = d.batches[d.turn];
        let full = size <= prev.arena.size && prev.offset + size > prev.arena.size;
        if full || prev.ops >= MAX_OPS || prev.bytes >= MAX_RETIRED { try submit(d); }
    }
    let b = d.batches[d.turn];
    if !d.active {
        try finish(d, b);
        try queue_result(d, invoke(Op.ResetCommandPool, d.device, b.pool, 0), "vkResetCommandPool");
        try queue_result(d, invoke(Op.ResetDescriptorPool, d.device, b.descriptors, 0), "vkResetDescriptorPool");
        let info: [long; 4] = [42, 0, 1, 0]; // ONE_TIME_SUBMIT
        try queue_result(d, invoke(Op.BeginCommandBuffer, b.cmd, ptr_addr(&info[0])), "vkBeginCommandBuffer");
        d.active = true;
        b.ops = 0;
        b.offset = 0;
    }
    b.ops++;
    b
}

// Each begin(size) admits one reservation. Vulkan guarantees a maximum
// required UBO offset alignment of 256; all uploads also start on that grid.
def reserve(d: Driver, b: Batch, size: long) -> Result<Range, Error> {
    if size > MAX_ARENA {
        let temp = try buffer(d, size, 1, true);
        // Freeing mapped memory implicitly unmaps it after execution.
        retire(d, Op.DestroyBuffer, temp.handle, size);
        retire(d, Op.FreeMemory, temp.memory);
        return { handle: temp.handle, offset: 0, address: temp.mapped }
    }
    // Repeated full-frame uploads should reuse their staging storage too.
    // Retain at most 16 MiB per slot; very large transfers use one-offs.
    if size > b.arena.size {
        let capacity = b.arena.size;
        while size > capacity { capacity *= 2; }
        let larger = try buffer(d, capacity, 0x11, true);
        retire_buffer(d, b.arena);
        b.arena = larger;
        b.offset = 0;
    }
    let offset = b.offset;
    b.offset += (size + 255) & -256;
    { handle: b.arena.handle, offset, address: b.arena.mapped + offset }
}

def barrier(b: Batch, from_stage: long, to_stage: long, src: long, dst: long) -> void {
    end_pass(b);
    let memory: [long; 3] = [46, 0, pair(src, dst)];
    invoke(Op.CmdPipelineBarrier, b.cmd, from_stage, to_stage, 0, 1, ptr_addr(&memory[0]), 0, 0, 0, 0);
}

// VkImageLayout also identifies the last access scope. Each image has one
// mip, one layer and one aspect. Repeated writes still need a dependency.
const COLOR = 2;
const DEPTH = 3;
const READ = 5;
const SRC = 6;
const DST = 7;
const PRESENT = 1000001002;

def stage(layout: long) -> long {
    match layout {
        COLOR => 0x400, DEPTH => 0x300, READ => 0x88, SRC => 0x1000, DST => 0x1000,
        PRESENT => 0x2000, _ => 1
    }
}

def access_mask(layout: long) -> long {
    match layout {
        COLOR => 0x180, DEPTH => 0x600, READ => 0x20, SRC => 0x800, DST => 0x1000, _ => 0
    }
}

def transition(b: Batch, image: Image, layout: long) -> void {
    let old = image.layout;
    if old == READ && layout == READ { return; }
    // Even a repeated transfer read must be recorded outside a render
    // pass. Another target may have opened one since the last copy.
    end_pass(b);
    if old == SRC && layout == SRC { return; }
    let info: [long; 9] = [
        45, 0, pair(access_mask(old), access_mask(layout)), pair(old, layout), -1, image.handle,
        image.aspect, 1, 1
    ];
    // Swapchain images discard their previous contents, but the layout
    // transition itself must wait for the presentation engine's release.
    let src = !old && layout == DST ? 0x1000 : stage(old);
    invoke(Op.CmdPipelineBarrier, b.cmd, src, stage(layout), 0, 0, 0, 0, 0, 1, ptr_addr(&info[0]));
    image.layout = layout;
}
