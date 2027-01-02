// Vulkan 1.1 Linux x64 ABI. Structs are local arrays of naturally aligned
// words in declaration order, with pair() for two consecutive uint32 fields.
// sType and pNext are always the first two words. Pointers never escape a call.
import std.syslib as dl;

export { Op, Wsi, Error, load, pair, invoke, wsi, checked, create, destroy, copy_bytes, API_1_1, RGBA, RGBA32F, MAX_SAMPLERS };

type Error = { code: str, message: str };
const API_1_1 = 0x00401000;
const RGBA = 37; // VK_FORMAT_R8G8B8A8_UNORM
const RGBA32F = 109; // VK_FORMAT_R32G32B32A32_SFLOAT
const MAX_SAMPLERS = 16;

enum Op {
    EnumerateInstanceVersion, CreateInstance, DestroyInstance, EnumeratePhysicalDevices,
    GetPhysicalDeviceProperties, GetPhysicalDeviceQueueFamilyProperties, GetPhysicalDeviceMemoryProperties,
    GetPhysicalDeviceFormatProperties, GetPhysicalDeviceImageFormatProperties, GetPhysicalDeviceFeatures,
    CreateDevice, DestroyDevice, GetDeviceQueue, DeviceWaitIdle,
    CreateCommandPool, DestroyCommandPool, AllocateCommandBuffers, ResetCommandPool,
    BeginCommandBuffer, EndCommandBuffer, QueueSubmit, CreateFence, DestroyFence, WaitForFences, ResetFences,
    AllocateMemory, FreeMemory, MapMemory, UnmapMemory,
    CreateBuffer, DestroyBuffer, GetBufferMemoryRequirements, BindBufferMemory,
    CreateImage, DestroyImage, GetImageMemoryRequirements, BindImageMemory, CreateImageView, DestroyImageView,
    CreateSampler, DestroySampler, CreateRenderPass, DestroyRenderPass, CreateFramebuffer, DestroyFramebuffer,
    CreateDescriptorPool, ResetDescriptorPool, DestroyDescriptorPool, AllocateDescriptorSets, UpdateDescriptorSets,
    CreateDescriptorSetLayout, DestroyDescriptorSetLayout, CreatePipelineLayout, DestroyPipelineLayout,
    CreateShaderModule, DestroyShaderModule, CreateGraphicsPipelines, DestroyPipeline,
    CmdPipelineBarrier, CmdBeginRenderPass, CmdEndRenderPass, CmdSetViewport, CmdSetScissor,
    CmdBindPipeline, CmdBindDescriptorSets, CmdBindVertexBuffers, CmdBindIndexBuffer, CmdDrawIndexed,
    CmdCopyBuffer, CmdCopyImage, CmdCopyBufferToImage, CmdCopyImageToBuffer, CmdBlitImage
}

enum Wsi {
    CreateXlibSurfaceKHR, DestroySurfaceKHR, GetPhysicalDeviceSurfaceSupportKHR,
    GetPhysicalDeviceSurfaceCapabilitiesKHR, GetPhysicalDeviceSurfaceFormatsKHR, GetPhysicalDeviceSurfacePresentModesKHR,
    CreateSemaphore, DestroySemaphore, CreateSwapchainKHR, DestroySwapchainKHR,
    GetSwapchainImagesKHR, AcquireNextImageKHR, QueuePresentKHR
}

let core: { Op => long } = {};
let swap: { Wsi => long } = {};
let ready = false;
let presentation = false;

// Only loader trampolines are shared. No device-specific function pointers.
def load(windowed: bool) -> Result<void, Error> {
    if !ready {
        if target.os != "linux" || target.arch != "x64" || !dl.ready() {
            fail { code: "unsupported", message: "Vulkan requires the Linux x64 shared library loader" }
        }
        for op in Op.cases {
            let name = "vk" + op.name();
            let p = dl.sym("libvulkan.so.1", name);
            if !p { fail { code: "unsupported", message: "missing Vulkan entry point: " + name } }
            core[op] = p;
        }
        let version: [u32; 1] = [0];
        if invoke(Op.EnumerateInstanceVersion, ptr_addr(&version[0])) || version[0] as long < API_1_1 {
            fail { code: "unsupported", message: "Vulkan 1.1 loader required" }
        }
        ready = true;
    }
    if windowed && !presentation {
        for op in Wsi.cases {
            let name = "vk" + op.name();
            let p = dl.sym("libvulkan.so.1", name);
            if !p { fail { code: "unsupported", message: "missing Vulkan presentation entry point: " + name } }
            swap[op] = p;
        }
        presentation = true;
    }
}

def pair(lo: long, hi: long) -> long { (lo & 0xffffffff) | (hi << 32) }

// VkResult is signed int32, including on 64-bit targets. Calls returning
// void ignore the result. Only integer/pointer arguments are passed, so
// unused trailing argument slots are ignored by the System V x64 callee.
def invoke(op: Op, a: long, b = 0, c = 0, d = 0, e = 0, f = 0, g = 0, h = 0, i = 0, j = 0) -> long {
    let args: [long; 10] = [a, b, c, d, e, f, g, h, i, j];
    dl.call(core[op]!, &args[0], 10) as i32 as long
}

def wsi(op: Wsi, a: long, b = 0, c = 0, d = 0, e = 0, f = 0) -> long {
    let args: [long; 6] = [a, b, c, d, e, f];
    dl.call(swap[op]!, &args[0], 6) as i32 as long
}

def checked(result: long, action: str) -> Result<void, Error> {
    if !result { return; }
    let code = match result {
        -4 => "lost", -7 => "unsupported", -8 => "unsupported", -9 => "unsupported",
        -11 => "unsupported", _ => "vulkan"
    };
    fail { code, message: f"{action}: VkResult {result}" }
}

def create(op: Op, parent: long, info: long) -> Result<long, Error> {
    let out: [long; 1] = [0];
    let r = invoke(op, parent, info, 0, ptr_addr(&out[0]));
    if r { try checked(r, "vk" + op.name()); }
    out[0]
}

def destroy(op: Op, device: long, handle: long) -> void {
    if handle { invoke(op, device, handle, 0); }
}

// All our transfers are tightly packed RGBA8 pixels, f32s or uint32s.
def copy_bytes(dst: long, src: long, size: long) -> void {
    let to_words: *u32 = ptr_from(dst);
    let from_words: *u32 = ptr_from(src);
    for i in 0..size / 4 {
        *to_words = *from_words;
        to_words += 1;
        from_words += 1;
    }
}
