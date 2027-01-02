// Device selection, fixed state and teardown, including partial opens.
import std.syslib as dl;
import std.window;
import { Op, Wsi, Error, pair, invoke, wsi, checked, create, destroy, RGBA, API_1_1, MAX_SAMPLERS } from vk_api;
import { Driver, Passes, Surface, init_batches, shutdown } from vk_queue;

export { Adapter, instance, adapters, setup, connect, disconnect, discard_swap, dispose };

type Adapter = { index: long, physical: long };

def instance(windowed: bool) -> Result<long, Error> {
    let app: [long; 6] = [0, 0, dl.cstr("std.gfx"), 0, 0, pair(0, API_1_1)];
    let extensions: [long; 2] = [dl.cstr("VK_KHR_surface"), dl.cstr("VK_KHR_xlib_surface")];
    let info: [long; 8] = [1, 0, 0, ptr_addr(&app[0]), 0, 0, windowed ? 2 : 0, ptr_addr(&extensions[0])];
    let out: [long; 1] = [0];
    try checked(invoke(Op.CreateInstance, ptr_addr(&info[0]), 0, ptr_addr(&out[0])), "vkCreateInstance");
    out[0]
}

// Honor the loader enumeration index when specified. Otherwise prefer a
// discrete GPU, then integrated/virtual, and only then CPU implementations.
def adapters(inst: long, adapter: long) -> Result<[Adapter], Error> {
    let physical: [long; 64] = [0; 64];
    let count: [u32; 1] = [64];
    let r = invoke(Op.EnumeratePhysicalDevices, inst, ptr_addr(&count[0]), ptr_addr(&physical[0]));
    if r != 5 { try checked(r, "vkEnumeratePhysicalDevices"); }
    if !count[0] { fail { code: "unsupported", message: "no Vulkan devices" } }
    if adapter < -1 || adapter >= count[0] as long { fail { code: "adapter", message: "Vulkan adapter index out of range" } }
    if adapter >= 0 { return [{ index: adapter, physical: physical[adapter] }] }
    let props: [u32; 256] = [0; 256];
    let kinds: [long] = [];
    for i in 0..count[0] as long {
        invoke(Op.GetPhysicalDeviceProperties, physical[i], ptr_addr(&props[0]));
        kinds += props[4] as long;
    }
    let order: [Adapter] = [];
    for kind in [2, 1, 3, 0, 4] {
        for i in 0..len(kinds) { if kinds[i] == kind { order += { index: i, physical: physical[i] }; } }
    }
    order
}

def connect(d: Driver, win: window.Window) -> Result<Surface, Error> {
    let info: [long; 5] = [1000004000, 0, 0, win.x_display(), win.native_handle()];
    let out: [long; 1] = [0];
    try checked(wsi(Wsi.CreateXlibSurfaceKHR, d.instance, ptr_addr(&info[0]), 0, ptr_addr(&out[0])), "vkCreateXlibSurfaceKHR");
    let s: Surface = { win, surface: out[0], swap: 0, w: 0, h: 0,
        requested_sync: true, synchronized: true, images: [], complete: [] };
    d.surfaces += s;
    s
}

def discard_swap(d: Driver, s: Surface) -> void {
    for sem in s.complete { wsi(Wsi.DestroySemaphore, d.device, sem, 0); }
    if s.swap { wsi(Wsi.DestroySwapchainKHR, d.device, s.swap, 0); }
    s.swap = 0;
    s.complete = [];
    s.images = [];
}

def disconnect(d: Driver, s: Surface) -> void {
    discard_swap(d, s);
    wsi(Wsi.DestroySurfaceKHR, d.instance, s.surface, 0);
}

def family(d: Driver) -> Result<long, Error> {
    let props: [u32; 384] = [0; 384]; // 64 VkQueueFamilyProperties
    let count: [u32; 1] = [64];
    invoke(Op.GetPhysicalDeviceQueueFamilyProperties, d.physical, ptr_addr(&count[0]), ptr_addr(&props[0]));
    for i in 0..count[0] as long {
        if !(props[6 * i] as long & 1) { continue }
        if len(d.surfaces) {
            let supported: [u32; 1] = [0];
            let r = wsi(Wsi.GetPhysicalDeviceSurfaceSupportKHR, d.physical, i, d.surfaces[0].surface, ptr_addr(&supported[0]));
            if r || !supported[0] { continue }
        }
        return i
    }
    fail { code: "unsupported", message: "no compatible Vulkan graphics queue" }
}

def optimal(d: Driver, format: long) -> long {
    let features: [u32; 3] = [0; 3];
    invoke(Op.GetPhysicalDeviceFormatProperties, d.physical, format, ptr_addr(&features[0]));
    features[1] as long
}

def properties(d: Driver) -> Result<void, Error> {
    let props: [long; 128] = [0; 128];
    invoke(Op.GetPhysicalDeviceProperties, d.physical, ptr_addr(&props[0]));
    let version = props[0] & 0xffffffff;
    if version < API_1_1 { fail { code: "unsupported", message: "Vulkan 1.1 device required" } }
    d.software = (props[2] & 0xffffffff) == 4;
    // VkPhysicalDeviceProperties starts with apiVersion, driverVersion,
    // vendorID, deviceID. The driver version encoding is vendor-specific.
    d.driver_version = (props[0] >>> 32) as str;
    d.vendor = (props[1] & 0xffffffff) as str;
    d.device_id = props[1] >>> 32;
    d.version = f"Vulkan {version >> 22}.{(version >> 12) & 1023}.{version & 4095}";
    let name: [byte] = [];
    let text: *byte = ptr_from(ptr_addr(&props[0]) + 20);
    for i in 0..256 { if !*text { break } name += *text; text += 1; }
    d.driver = from_bytes(name);
    // VkPhysicalDeviceLimits starts at byte 296. Read the uint32 fields
    // using their offsets from vulkan_core.h (Linux x86-64).
    let limits = ptr_addr(&props[37]);
    d.max_size = min(limit(limits, 4), min(limit(limits, 280), limit(limits, 284)));
    d.max_size = min(d.max_size, min(limit(limits, 364), limit(limits, 368)));
    d.max_attributes = min(64, limit(limits, 128));
    d.max_index = limit(limits, 260);
    d.max_allocations = limit(limits, 36);
    d.max_textures = min(MAX_SAMPLERS, min(limit(limits, 68), limit(limits, 80)));
    d.max_textures = min(d.max_textures, min(limit(limits, 96), limit(limits, 116)));
    let memory: [u32; 132] = [0; 132];
    invoke(Op.GetPhysicalDeviceMemoryProperties, d.physical, ptr_addr(&memory[0]));
    for i in 0..memory[0] as long { d.memory_types += memory[1 + 2 * i] as long; }
    // SAMPLED_IMAGE | COLOR_ATTACHMENT | COLOR_ATTACHMENT_BLEND | LINEAR,
    // plus BLIT_SRC for presentation. Both depth formats have >=24 bits.
    let required = len(d.surfaces) ? 0x1581 : 0x1181;
    if (optimal(d, RGBA) & required) != required { fail { code: "unsupported", message: "Vulkan RGBA8 support required" } }
    // DEPTH_STENCIL_ATTACHMENT | SAMPLED_IMAGE | TRANSFER_SRC | TRANSFER_DST.
    for format in [125, 126] {
        if (optimal(d, format) & 0xc201) == 0xc201 { d.depth_format = format; return; }
    }
    fail { code: "unsupported", message: "no sampleable Vulkan depth format with at least 24 bits" }
}

def limit(base: long, offset: long) -> long {
    let field: *u32 = ptr_from(base + offset);
    *field as long
}

// Check the exact optimal 2D image usage, not just sampling support. No
// transfer, linear filtering or blending features are needed for RGBA32F.
def float_color(d: Driver) -> bool {
    let p = d.rgba32f;
    if (optimal(d, p.format) & 0x81) != 0x81 { return false } // SAMPLED_IMAGE | COLOR_ATTACHMENT
    let props: [u32; 8] = [0; 8];
    if invoke(Op.GetPhysicalDeviceImageFormatProperties, d.physical, p.format, 1, 0, p.usage, 0, ptr_addr(&props[0])) {
        return false
    }
    // VkImageFormatProperties.maxExtent and sampleCounts (SAMPLE_COUNT_1_BIT).
    props[0] as long >= d.max_size && props[1] as long >= d.max_size && (props[5] & 1) != 0
}

// Load and clear passes of one format are compatible. Their attachments stay
// in optimal attachment layouts; explicit barriers surround transfers and sampling.
def render_pass(d: Driver, format: long, load_op: long) -> Result<long, Error> {
    let attachments: [long; 9] = [
        pair(0, format), pair(1, load_op), pair(0, 2), pair(1, 2), pair(2, 0),
        pair(d.depth_format, 1), pair(load_op, 0), pair(2, 1), pair(3, 3)
    ];
    let refs: [long; 2] = [pair(0, 2), pair(1, 3)];
    let subpass: [long; 9] = [0, 0, 0, 1, ptr_addr(&refs[0]), 0, ptr_addr(&refs[1]), 0, 0];
    let info: [long; 8] = [38, 0, pair(0, 2), ptr_addr(&attachments[0]), 1, ptr_addr(&subpass[0]), 0, 0];
    try create(Op.CreateRenderPass, d.device, ptr_addr(&info[0]))
}

def init_passes(d: Driver, p: Passes) -> Result<void, Error> {
    p.load = try render_pass(d, p.format, 0);
    p.clear = try render_pass(d, p.format, 1);
}

def sampler(d: Driver, filter: long) -> Result<long, Error> {
    let info: [long; 10] = [31, 0, pair(0, filter), filter, pair(2, 2), 2, 0, 0, 0, 0]; // CLAMP_TO_EDGE
    try create(Op.CreateSampler, d.device, ptr_addr(&info[0]))
}

def setup(d: Driver, win: window.Window?) -> Result<void, Error> {
    if let some(w) = win { let _ = try connect(d, w); }
    try properties(d);
    d.family = try family(d);
    let priority: [f32; 1] = [1.0];
    let request: [long; 5] = [2, 0, pair(0, d.family), 1, ptr_addr(&priority[0])];
    let extensions: [long; 1] = [dl.cstr("VK_KHR_swapchain")];
    // Without fullDrawIndexUint32 only 24 bits of a uint32 index are portable.
    let supported: [u32; 55] = [0; 55];
    invoke(Op.GetPhysicalDeviceFeatures, d.physical, ptr_addr(&supported[0]));
    let enabled: [u32; 55] = [0; 55];
    enabled[1] = supported[1];
    if !enabled[1] { d.max_index = min(d.max_index, 0xffffff); }
    let info: [long; 9] = [
        3, 0, pair(0, 1), ptr_addr(&request[0]), 0, 0, win ? 1 : 0, ptr_addr(&extensions[0]), ptr_addr(&enabled[0])
    ];
    d.device = try create(Op.CreateDevice, d.physical, ptr_addr(&info[0]));
    let out: [long; 1] = [0];
    invoke(Op.GetDeviceQueue, d.device, d.family, 0, ptr_addr(&out[0]));
    d.queue = out[0];
    try init_passes(d, d.rgba8);
    if float_color(d) { try init_passes(d, d.rgba32f); }
    d.nearest = try sampler(d, 0);
    d.linear = try sampler(d, 1);
    try init_batches(d, win != none);
}

def dispose(d: Driver) -> void {
    for s in d.surfaces { disconnect(d, s); }
    d.surfaces = [];
    if !d.device { return; }
    shutdown(d);
    destroy(Op.DestroySampler, d.device, d.linear);
    destroy(Op.DestroySampler, d.device, d.nearest);
    for p in [d.rgba8, d.rgba32f] {
        destroy(Op.DestroyRenderPass, d.device, p.clear);
        destroy(Op.DestroyRenderPass, d.device, p.load);
    }
    invoke(Op.DestroyDevice, d.device, 0);
    d.device = 0;
}
