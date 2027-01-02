// Vulkan raster backend for std.gfx. The public layer validates ownership,
// sizes and layouts. These integer IDs are device-local; -id denotes the
// borrowed depth view. No Vulkan object handle escapes this backend.
import std.window;
import std.img;
import std.color;
import vk_api as api;
import { Op, pair, invoke, checked, create, destroy, copy_bytes, RGBA } from vk_api;
import vk_stages as stages;
import vk_device as device;
import vk_queue as q;
import vk_pipeline as pipes;
import vk_surface as surface;

export {
    Driver, Error, Linked, available, indices, open, close, set_vsync, present, finish,
    create_target, release_target, linear, clear, upload, capture, copy,
    mesh, release_mesh, instances, update, release_instances, pipeline, release_pipeline, draw
};

type Driver = q.Driver;
type Error = api.Error;
type Linked = { program: long, vectors: long, samplers: long };

def available() -> bool { api.load(false) is Ok<void> && stages.load() is Ok<void> }

// Only the loader index, never a physical device handle, survives this instance.
def indices(windowed: bool) -> Result<[long], Error> {
    try api.load(windowed);
    try stages.load();
    let instance = try device.instance(windowed);
    defer { invoke(Op.DestroyInstance, instance, 0); }
    let choices = try device.adapters(instance, -1);
    choices.map(a => a.index)
}

def candidate(instance: long, a: device.Adapter, win: window.Window?) -> Result<Driver, Error> {
    let d: Driver = {
        instance, physical: a.physical, device: 0, family: 0, queue: 0, driver: "", version: "", software: false,
        adapter: a.index, vendor: "", device_id: 0, driver_version: "",
        max_size: 0, max_attributes: 0, max_textures: 0, max_index: 0, max_allocations: 0, allocated: 0,
        memory_types: [], depth_format: 0,
        // SAMPLED | COLOR_ATTACHMENT; only RGBA8 allows TRANSFER_SRC and DST.
        rgba8: { format: RGBA, usage: 0x17, load: 0, clear: 0 },
        rgba32f: { format: api.RGBA32F, usage: 0x14, load: 0, clear: 0 },
        nearest: 0, linear: 0, batches: [], turn: 0, active: false,
        lost: false, closing: false, serial: 1, targets: {}, meshes: {}, streams: {}, programs: {}, surfaces: []
    };
    if let { error: e } = device.setup(d, win) { device.dispose(d); fail e }
    if win {
        if let { error: e } = surface.rebuild(d, d.surfaces[0]) { device.dispose(d); fail e }
    }
    d
}

def open(w: window.Window?, adapter = -1) -> Result<Driver, Error> {
    try api.load(w != none);
    try stages.load();
    let instance = try device.instance(w != none);
    let adapters = try device.adapters(instance, adapter) catch e => {
        invoke(Op.DestroyInstance, instance, 0);
        fail e
    };
    let last: Error = { code: "unsupported", message: "no suitable Vulkan device" };
    for a in adapters {
        let attempt = candidate(instance, a, w);
        if let { value: driver } = attempt { return driver }
        if let { error: e } = attempt { last = e; }
    }
    invoke(Op.DestroyInstance, instance, 0);
    fail last
}

def close(d: Driver) -> void {
    if d.closing { return; }
    d.closing = true;
    invoke(Op.DeviceWaitIdle, d.device);
    for id in keys(d.programs) { release_pipeline(d, id); }
    for id in keys(d.meshes) { release_mesh(d, id); }
    for id in keys(d.streams) { release_instances(d, id); }
    for id in keys(d.targets) { release_target(d, id); }
    device.dispose(d);
    invoke(Op.DestroyInstance, d.instance, 0);
    d.instance = 0;
}

// Measure completed work, including any previously submitted full batch.
def finish(d: Driver) -> Result<void, Error> {
    if d.lost { fail { code: "lost", message: "Vulkan queue lost" } }
    if d.active { try q.submit(d); }
    for b in d.batches { try q.finish(d, b); }
}

def set_vsync(d: Driver, w: window.Window, enabled: bool) -> Result<bool, Error> {
    surface.set_vsync(d, w, enabled)
}

def present(d: Driver, name: long, w: window.Window) -> Result<void, Error> {
    try surface.show(d, d.targets[name]!, w);
}

// ----- Color and depth attachments -----

def attachment(d: Driver, t: q.Target, depth: bool) -> Result<void, Error> {
    let a = depth ? t.z : t.rgba;
    let format = depth ? d.depth_format : t.passes.format;
    let usage = depth ? 0x27 : t.passes.usage;
    let info: [long; 11] = [
        14, 0, pair(0, 1), pair(format, t.w), pair(t.h, 1), pair(1, 1), 1, usage, 0, 0, 0
    ];
    a.handle = try create(Op.CreateImage, d.device, ptr_addr(&info[0]));
    a.memory = try q.allocate(d, a.handle, true, false);
    let view: [long; 10] = [15, 0, 0, a.handle, pair(1, format), 0, 0, a.aspect, 1, 1];
    a.view = try create(Op.CreateImageView, d.device, ptr_addr(&view[0]));
}

def storage(d: Driver, t: q.Target) -> Result<void, Error> {
    try attachment(d, t, false);
    try attachment(d, t, true);
    let views: [long; 2] = [t.rgba.view, t.z.view];
    let info: [long; 8] = [37, 0, 0, t.passes.load, 2, ptr_addr(&views[0]), pair(t.w, t.h), 1];
    t.framebuffer = try create(Op.CreateFramebuffer, d.device, ptr_addr(&info[0]));
}

def create_target(d: Driver, w: long, h: long, float_color: bool) -> Result<long, Error> {
    let b = try q.begin(d);
    let t: q.Target = {
        w, h, passes: float_color ? d.rgba32f : d.rgba8, framebuffer: 0, linear: false,
        rgba: { handle: 0, memory: 0, view: 0, layout: 0, aspect: 1 },
        z: { handle: 0, memory: 0, view: 0, layout: 0, aspect: 2 }
    };
    let id = d.serial++;
    d.targets[id] = t;
    if let { error: e } = storage(d, t) { release_target(d, id); fail e }
    begin_pass(t, b, id, true, 0);
    id
}

def release_target(d: Driver, name: long) -> void {
    let t = d.targets.remove(name)!;
    q.retire(d, Op.DestroyFramebuffer, t.framebuffer);
    for a in [t.rgba, t.z] {
        q.retire(d, Op.DestroyImageView, a.view);
        q.retire(d, Op.DestroyImage, a.handle);
        let bytes = a.aspect == 1 && t.passes.format == api.RGBA32F ? 16 : 4;
        q.retire(d, Op.FreeMemory, a.memory, bytes * t.w * t.h);
    }
}

def linear(d: Driver, name: long, filtered: bool) -> void {
    let t = d.targets[name]!;
    t.linear = filtered;
}

// Keep a render pass open across draws into the same target. A sampled
// input requiring a layout transition closes it before this point.
def begin_pass(t: q.Target, b: q.Batch, name: long, reset: bool, value: long) -> void {
    if !reset && b.pass == name { return; }
    q.transition(b, t.rgba, q.COLOR);
    q.transition(b, t.z, q.DEPTH);
    let values: [f32; 8] = [
        color.red(value) as f32 / 255f, color.green(value) as f32 / 255f,
        color.blue(value) as f32 / 255f, color.alpha(value) as f32 / 255f, 1f, 0f, 0f, 0f
    ];
    let area: [long; 2] = [0, pair(t.w, t.h)];
    let info: [long; 8] = [
        43, 0, reset ? t.passes.clear : t.passes.load, t.framebuffer, 0, area[1], 2, ptr_addr(&values[0])
    ];
    invoke(Op.CmdBeginRenderPass, b.cmd, ptr_addr(&info[0]), 0);
    let viewport: [f32; 6] = [0f, 0f, t.w as f32, t.h as f32, 0f, 1f];
    invoke(Op.CmdSetViewport, b.cmd, 0, 1, ptr_addr(&viewport[0]));
    invoke(Op.CmdSetScissor, b.cmd, 0, 1, ptr_addr(&area[0]));
    b.pass = name;
}

def clear(d: Driver, name: long, value: long) -> Result<void, Error> {
    begin_pass(d.targets[name]!, try q.begin(d), name, true, value);
}

// GLES-compatible y=0 is the bottom of a target, but CPU images are top
// first. Flip directly into/out of coherent storage without a second image.
def flip(dst: long, src: long, w: long, h: long) -> void {
    let stride = 4 * w;
    for y in 0..h { copy_bytes(dst + stride * y, src + stride * (h - 1 - y), stride); }
}

def upload(d: Driver, name: long, im: img.Image, x: long, y: long) -> Result<void, Error> {
    let t = d.targets[name]!;
    let b = try q.begin(d, len(im.px));
    let src = try q.reserve(d, b, len(im.px));
    flip(src.address, ptr_addr(&im.px[0]), im.w, im.h);
    q.transition(b, t.rgba, q.DST);
    let region: [long; 7] = [src.offset, 0, 1, pair(0, 1), pair(x, y), pair(0, im.w), pair(im.h, 1)];
    invoke(Op.CmdCopyBufferToImage, b.cmd, src.handle, t.rgba.handle, q.DST, 1, ptr_addr(&region[0]));
}

def capture(d: Driver, name: long) -> Result<img.Image, Error> {
    let t = d.targets[name]!;
    let b = try q.begin(d);
    let dst = try q.buffer(d, 4 * t.w * t.h, 2, true, true);
    q.transition(b, t.rgba, q.SRC);
    let region: [long; 7] = [0, 0, 1, pair(0, 1), 0, pair(0, t.w), pair(t.h, 1)];
    invoke(Op.CmdCopyImageToBuffer, b.cmd, t.rgba.handle, q.SRC, dst.handle, 1, ptr_addr(&region[0]));
    q.barrier(b, 0x1000, 0x4000, 0x1000, 0x2000); // transfer write -> host read
    if let { error: e } = q.submit(d) { q.retire_buffer(d, dst); fail e }
    if let { error: e } = q.finish(d, b) { q.retire_buffer(d, dst); fail e }
    let im = img.create(t.w, t.h);
    flip(ptr_addr(&im.px[0]), dst.mapped, t.w, t.h);
    q.free_buffer(d, dst);
    im
}

def copy_attachment(b: q.Batch, dst: q.Image, src: q.Image, w: long, h: long) -> void {
    q.transition(b, src, q.SRC);
    q.transition(b, dst, q.DST);
    let aspect = src.aspect as u32;
    let region: [u32; 17] = [aspect, 0, 0, 1, 0, 0, 0, aspect, 0, 0, 1, 0, 0, 0, w as u32, h as u32, 1];
    invoke(Op.CmdCopyImage, b.cmd, src.handle, q.SRC, dst.handle, q.DST, 1, ptr_addr(&region[0]));
}

def copy(d: Driver, dst: long, src: long, depth: bool) -> Result<void, Error> {
    let b = try q.begin(d);
    let from_target = d.targets[src]!;
    let t = d.targets[dst]!;
    copy_attachment(b, t.rgba, from_target.rgba, t.w, t.h);
    if depth { copy_attachment(b, t.z, from_target.z, t.w, t.h); }
}

// ----- Indexed geometry and draws -----

def transfer(b: q.Batch, src: q.Range, dest: q.Buffer, size: long, replacing: bool) -> void {
    q.end_pass(b);
    if replacing {
        // Stream reuse: order after earlier vertex reads and transfer writes,
        // including a second update before the first draw.
        q.barrier(b, 0x1004, 0x1000, 0x1004, 0x1000);
    }
    let region: [long; 3] = [src.offset, 0, size];
    invoke(Op.CmdCopyBuffer, b.cmd, src.handle, dest.handle, 1, ptr_addr(&region[0]));
    q.barrier(b, 0x1000, 4, 0x1000, 6); // TRANSFER_WRITE -> INDEX_READ | VERTEX_ATTRIBUTE_READ
}

def mesh(d: Driver, vertices: [f32], elements: [u32]) -> Result<long, Error> {
    if len(vertices) > d.max_index {
        for i in elements {
            if i as long > d.max_index { fail { code: "index", message: "vertex index exceeds Vulkan device limit" } }
        }
    }
    let offset = 4 * len(vertices);
    let size = offset + 4 * len(elements);
    let b = try q.begin(d, size);
    let src = try q.reserve(d, b, size);
    let storage = try q.buffer(d, size, 0xc2); // TRANSFER_DST | VERTEX_BUFFER | INDEX_BUFFER
    copy_bytes(src.address, ptr_addr(&vertices[0]), offset);
    copy_bytes(src.address + offset, ptr_addr(&elements[0]), size - offset);
    transfer(b, src, storage, size, false);
    let id = d.serial++;
    d.meshes[id] = { storage, offset, count: len(elements) };
    id
}

def release_mesh(d: Driver, name: long) -> void {
    q.retire_buffer(d, d.meshes.remove(name)!.storage);
}

def instances(d: Driver) -> long {
    let id = d.serial++;
    d.streams[id] = q.empty();
    id
}

def update(d: Driver, name: long, data: [f32]) -> Result<void, Error> {
    let size = 4 * len(data);
    if !size { return; }
    let b = try q.begin(d, size);
    let src = try q.reserve(d, b, size);
    let dest = d.streams[name]!;
    let reuse = dest.size >= size;
    if !reuse {
        let fresh = try q.buffer(d, size, 0x82);
        q.retire_buffer(d, dest);
        dest = fresh;
        d.streams[name] = dest;
    }
    copy_bytes(src.address, ptr_addr(&data[0]), size);
    transfer(b, src, dest, size, reuse);
}

def release_instances(d: Driver, name: long) -> void {
    q.retire_buffer(d, d.streams.remove(name)!);
}

def pipeline(d: Driver, vertex: str, fragment: str, layout: [long], depth: bool, blend: bool,
    write_depth: bool, bias_bits: long, depth_equal: bool, cull_back: bool) -> Result<Linked, Error> {
    let p = try pipes.link(d, vertex, fragment, layout, depth, blend, write_depth, bias_bits, depth_equal, cull_back);
    let program = d.serial++;
    d.programs[program] = p;
    { program, vectors: p.vectors, samplers: p.samplers }
}

def release_pipeline(d: Driver, program: long) -> void {
    pipes.release(d, d.programs.remove(program)!);
}

def draw(d: Driver, name: long, program: long, vao: long, split: long, stream: long, count: long,
    data: [f32], textures: [long]) -> Result<void, Error> {
    let p = d.programs[program]!;
    let m = d.meshes[vao]!;
    let t = d.targets[name]!;
    let pipeline = try pipes.variant(d, p, split, t.passes);
    let b = try q.begin(d, 16 * p.vectors);
    try pipes.bind(d, b, p, data, textures);
    begin_pass(t, b, name, false, 0);
    invoke(Op.CmdBindPipeline, b.cmd, 0, pipeline);
    let buffers: [long; 2] = [m.storage.handle, stream ? d.streams[stream]!.handle : 0];
    let offsets: [long; 2] = [0, 0];
    invoke(Op.CmdBindVertexBuffers, b.cmd, 0, stream ? 2 : 1, ptr_addr(&buffers[0]), ptr_addr(&offsets[0]));
    invoke(Op.CmdBindIndexBuffer, b.cmd, m.storage.handle, m.offset, 1); // UINT32
    invoke(Op.CmdDrawIndexed, b.cmd, m.count, count, 0, 0, 0);
}
