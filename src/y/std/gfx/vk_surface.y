// Xlib presentation is a transfer, never a CPU readback. Each window owns
// a swapchain, each image its present semaphore (reusable on reacquisition),
// each recording batch its own acquire semaphore (reusable after the fence).
import std.window;
import { Op, Wsi, Error, pair, invoke, wsi, checked, RGBA } from vk_api;
import { Driver, Surface, Target, Image, begin, submit, transition, SRC, DST, PRESENT } from vk_queue;
import { connect, disconnect, discard_swap } from vk_device;

export { rebuild, set_vsync, show };

const SUBOPTIMAL = 1000001003;
const OUT_OF_DATE = -1000001004;
const IMMEDIATE = 0;
const FIFO = 2;

// FIFO is guaranteed. MAILBOX still waits for vertical blank to display an
// image; only advertise VSync off if this surface supports IMMEDIATE.
def immediate(d: Driver, s: Surface) -> Result<bool, Error> {
    let modes: [u32; 64] = [0; 64];
    let count: [u32; 1] = [64];
    let r = wsi(Wsi.GetPhysicalDeviceSurfacePresentModesKHR, d.physical, s.surface, ptr_addr(&count[0]), ptr_addr(&modes[0]));
    if r != 5 { try checked(r, "vkGetPhysicalDeviceSurfacePresentModesKHR"); }
    for i in 0..count[0] as long { if modes[i] as long == IMMEDIATE { return true } }
    false
}

def format(d: Driver, s: Surface) -> Result<long, Error> {
    let formats: [long; 128] = [0; 128];
    let count: [u32; 1] = [128];
    let r = wsi(Wsi.GetPhysicalDeviceSurfaceFormatsKHR, d.physical, s.surface, ptr_addr(&count[0]), ptr_addr(&formats[0]));
    if r != 5 { try checked(r, "vkGetPhysicalDeviceSurfaceFormatsKHR"); }
    for i in 0..count[0] as long {
        // Keep encoded bytes unchanged. Blitting to an sRGB format would
        // apply a second gamma conversion to the game's final colors.
        let f = formats[i] || RGBA;
        if f != 44 && f != RGBA { continue } // B8G8R8A8 or R8G8B8A8 UNORM, SRGB_NONLINEAR color space
        let features: [u32; 3] = [0; 3];
        invoke(Op.GetPhysicalDeviceFormatProperties, d.physical, f, ptr_addr(&features[0]));
        if features[1] as long & 0x800 { return f }
    }
    fail { code: "unsupported", message: "Xlib surface requires an RGBA8 or BGRA8 blit destination" }
}

def build(d: Driver, s: Surface, synchronized: bool) -> Result<void, Error> {
    let caps: [u32; 13] = [0; 13];
    try checked(wsi(Wsi.GetPhysicalDeviceSurfaceCapabilitiesKHR, d.physical, s.surface, ptr_addr(&caps[0])), "vkGetPhysicalDeviceSurfaceCapabilitiesKHR");
    if !(caps[12] as long & 2) { fail { code: "unsupported", message: "Vulkan surface does not accept transfers" } }
    let f = try format(d, s);
    let n = caps[0] as long + 1;
    if caps[1] { n = min(n, caps[1] as long); }
    let w = caps[2] as long;
    let h = caps[3] as long;
    if w == 0xffffffff {
        w = min(max(s.win.width(), caps[4] as long), caps[6] as long);
        h = min(max(s.win.height(), caps[5] as long), caps[7] as long);
    }
    if !w || !h { fail { code: "size", message: "empty Vulkan surface extent" } }
    let alpha = caps[11] as long;
    let info: [long; 13] = [
        1000001000, 0, 0, s.surface, pair(n, f), pair(0, w), pair(h, 1), 2, 0, 0,
        pair(caps[10] as long, alpha & -alpha), pair(synchronized ? FIFO : IMMEDIATE, 1), 0 // clipped
    ];
    let out: [long; 1] = [0];
    try checked(wsi(Wsi.CreateSwapchainKHR, d.device, ptr_addr(&info[0]), 0, ptr_addr(&out[0])), "vkCreateSwapchainKHR");
    s.swap = out[0];
    s.w = w;
    s.h = h;
    let images: [long; 64] = [0; 64];
    let count: [u32; 1] = [64];
    try checked(wsi(Wsi.GetSwapchainImagesKHR, d.device, s.swap, ptr_addr(&count[0]), ptr_addr(&images[0])), "vkGetSwapchainImagesKHR");
    let semaphore: [long; 3] = [9, 0, 0];
    for i in 0..count[0] as long {
        try checked(wsi(Wsi.CreateSemaphore, d.device, ptr_addr(&semaphore[0]), 0, ptr_addr(&out[0])), "vkCreateSemaphore");
        s.images += images[i];
        s.complete += out[0];
    }
}

def idle(d: Driver) -> Result<void, Error> {
    try checked(invoke(Op.DeviceWaitIdle, d.device), "vkDeviceWaitIdle");
}

def configure(d: Driver, s: Surface, enabled: bool, force = false) -> Result<void, Error> {
    if !force && s.swap && s.requested_sync == enabled { return; }
    let synchronized = enabled || !(try immediate(d, s));
    if force || !s.swap || s.synchronized != synchronized {
        if s.swap { try idle(d); discard_swap(d, s); }
        if let { error: e } = build(d, s, synchronized) { discard_swap(d, s); fail e }
        s.synchronized = synchronized;
    }
    s.requested_sync = enabled;
}

// Recheck the window's modes on resize and OUT_OF_DATE, even after falling
// back to FIFO. Do not idle or replace a live swapchain for a no-op toggle.
def rebuild(d: Driver, s: Surface) -> Result<void, Error> {
    try configure(d, s, s.requested_sync, force: true);
}

def surface(d: Driver, win: window.Window) -> Result<Surface, Error> {
    let found: Surface? = none;
    let i = len(d.surfaces);
    while i {
        i--;
        let s = d.surfaces[i];
        if !s.win.alive() {
            try idle(d);
            disconnect(d, s);
            d.surfaces.remove(i);
        } else if s.win == win { found = some(s); }
    }
    if let some(s) = found { return s }
    let s = try connect(d, win);
    // The initial surface participated in queue-family selection. Check
    // later windows against that same family before creating a swapchain.
    let supported: [u32; 1] = [0];
    let r = wsi(Wsi.GetPhysicalDeviceSurfaceSupportKHR, d.physical, d.family, s.surface, ptr_addr(&supported[0]));
    if r || !supported[0] {
        disconnect(d, s);
        d.surfaces.pop();
        try checked(r, "vkGetPhysicalDeviceSurfaceSupportKHR");
        fail { code: "unsupported", message: "Vulkan queue cannot present to this window" }
    }
    s
}

def set_vsync(d: Driver, win: window.Window, enabled: bool) -> Result<bool, Error> {
    let s = try surface(d, win);
    try configure(d, s, enabled);
    s.synchronized
}

def show(d: Driver, t: Target, win: window.Window) -> Result<void, Error> {
    let s = try surface(d, win);
    if !s.swap || s.w != win.width() || s.h != win.height() { try rebuild(d, s); }
    let b = try begin(d);
    let index: [u32; 1] = [0];
    for attempt in 0..2 {
        let a = wsi(Wsi.AcquireNextImageKHR, d.device, s.swap, -1, b.acquired, 0, ptr_addr(&index[0]));
        if a == OUT_OF_DATE && !attempt { try rebuild(d, s); continue }
        if a != SUBOPTIMAL { try checked(a, "vkAcquireNextImageKHR"); }
        let i = index[0] as long;
        let dest: Image = { handle: s.images[i], memory: 0, view: 0, layout: 0, aspect: 1 };
        transition(b, t.rgba, SRC);
        transition(b, dest, DST);
        // Source textures use GLES's bottom-left origin, X11 uses top-left.
        let region: [long; 10] = [
            1, pair(0, 1), pair(0, t.h), pair(0, t.w), pair(0, 1),
            1, pair(0, 1), 0, pair(0, s.w), pair(s.h, 1)
        ];
        invoke(Op.CmdBlitImage, b.cmd, t.rgba.handle, SRC, dest.handle, DST, 1, ptr_addr(&region[0]), 0);
        transition(b, dest, PRESENT);
        let complete: [long; 1] = [s.complete[i]];
        try submit(d, complete[0]);
        let swaps: [long; 1] = [s.swap];
        let info: [long; 8] = [1000001001, 0, 1, ptr_addr(&complete[0]), 1, ptr_addr(&swaps[0]), ptr_addr(&index[0]), 0];
        let r = wsi(Wsi.QueuePresentKHR, d.queue, ptr_addr(&info[0]));
        if r == OUT_OF_DATE && !attempt {
            try rebuild(d, s);
            b = try begin(d);
            continue
        }
        if r && r != SUBOPTIMAL {
            try idle(d);
            discard_swap(d, s);
            try checked(r, "vkQueuePresentKHR");
        }
        if r == SUBOPTIMAL || a == SUBOPTIMAL { s.w = 0; }
        return;
    }
}
