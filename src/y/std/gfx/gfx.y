// One ordered raster queue per device, used on the opening thread. Backend
// selection happens at open, never between two draws to the same target.
// Resource records are handles: pass the record itself; don't copy its fields.
// Closing a handle invalidates all aliases. Device close retires its children.
import std.syslib as dl;
import std.window;
import std.img;
import std.color;
import std.env;
import vk;
import wgl;

export {
    Error, Color, Device, Texture, Mesh, Instances, Pipeline, Program, Profile, Probe, measure, finish,
    open, close, make_current, set_vsync, vsync, present, surface_count, render_target, depth_view, texture, upload, upload_at, resize, clear,
    capture, copy_from, gles_name, linear, mesh, instances, update, pipeline, raster, draw, draw_instanced
};

type Error = vk.Error;
type Color = color.Color;
type Surface = { win: window.Window, handle: long, interval: long };

/** One raster device. Treat fields as read-only. Allocations counts all
color/depth attachment sets; live_targets counts the sets still in use.
Uploads counts CPU images. Driver names the renderer; version names its API.
Adapter is the backend's enumeration index, or -1 for a display default.
Float_color indicates support for nearest-sampled RGBA32F targets. */
type Device = {
    backend: str, driver: str, version: str, max_size: long, max_attributes: long, max_textures: long,
    adapter: long, vendor: str, device_id: long, driver_version: str,
    readbacks: long, draws: long, uploads: long, allocations: long, copies: long, presents: long,
    live_targets: long, serial: long, software: bool, float_color: bool, vulkan: long,
    closed: bool, display: long, config: long, context: long, pbuffer: long,
    owner: window.Window?, native: long, visual: long, min_interval: long, max_interval: long, surfaces: [Surface],
    // Set by drivers that queue frames asynchronously and pace them to the display:
    // the last measured GPU completion time, and the shortest useful frame period.
    gpu_us: long, refresh_us: long
};

/** A single-sample target with at least 24 bits of depth, or its borrowed
depth sampler. Float_color identifies the owner's RGBA32F color attachment
instead of RGBA8. Texture coordinates start at bottom left; img.Image is top first.
Treat fields as read-only. Revision tracks writes to this attachment. */
type Texture = {
    device: Device, w: long, h: long, name: long, fbo: long, depth: long, closed: bool,
    revision: long, filtered: bool, float_color: bool, sample_depth: bool, depth_only: bool,
    depth_revision: long, depth_sampler: Texture?
};
/** Indexed triangles with tightly interleaved f32 attributes, uploaded once. */
type Mesh = { device: Device, layout: [long], count: long, vao: long, vbo: long, ebo: long, closed: bool };
/** A reusable GPU stream of interleaved f32 records. Count and capacity are
in instances, not floats. The layout is fixed at creation. */
type Instances = {
    device: Device, layout: [long], step: long, count: long, capacity: long, vbo: long, closed: bool
};
/** Checked stage pair returned by gpu_raster(vertex, fragment). Layout
entries count f32 components. Each uniform field occupies one vec4 slot. */
type Program = { vertex: str, fragment: str, layout: [long], vectors: long, samplers: long };
/** Linked shader stages and their vertex, resource and fixed-function state. */
type Pipeline = {
    device: Device, layout: [long], program: long, depth: bool, blend: bool, write_depth: bool,
    bias_bits: long, depth_equal: bool, cull_back: bool,
    data_location: long, active_vectors: long, vectors: long, samplers: long, closed: bool
};

def err(code: str, message: str) -> Error { { code, message } }

// Keep private queue state and its full driver type graph out of every
// exported texture, mesh and scene signature. A closed device never reuses
// its key. Like the EGL display table this is owned by the graphics thread.
let drivers: { long => vk.Driver } = {};
let next_driver = 1;

// ----- Native ABI. Only PolygonOffset takes floats by value. -----

enum E {
    GetProcAddress, Initialize, BindAPI, ChooseConfig, GetConfigAttrib, CreateContext,
    CreatePbufferSurface, CreateWindowSurface, GetCurrentContext, MakeCurrent,
    SwapInterval, SwapBuffers, DestroySurface, DestroyContext, Terminate, GetError
}

enum G {
    GetString, GetIntegerv, GetError, Finish, Enable, Disable, Viewport, ClearBufferfv,
    DepthMask, DepthFunc, PolygonOffset, FrontFace, CullFace, BlendFuncSeparate, ColorMask, PixelStorei,
    GenTextures, DeleteTextures, ActiveTexture, BindTexture, TexParameteri, TexStorage2D, TexSubImage2D,
    GenRenderbuffers, DeleteRenderbuffers, BindRenderbuffer, RenderbufferStorage,
    GenFramebuffers, DeleteFramebuffers, BindFramebuffer, FramebufferTexture2D, FramebufferRenderbuffer,
    CheckFramebufferStatus, BlitFramebuffer, ReadPixels,
    GenVertexArrays, DeleteVertexArrays, BindVertexArray, GenBuffers, DeleteBuffers,
    BindBuffer, BufferData, BufferSubData, EnableVertexAttribArray,
    VertexAttribPointer, VertexAttribDivisor, DrawElements, DrawElementsInstanced,
    CreateShader, DeleteShader, ShaderSource, CompileShader, GetShaderiv, GetShaderInfoLog,
    CreateProgram, DeleteProgram, AttachShader, LinkProgram, GetProgramiv, GetProgramInfoLog,
    UseProgram, GetActiveAttrib, GetAttribLocation, GetActiveUniform, GetUniformLocation, Uniform1i, Uniform4fv
}

const EGL = "libEGL.so.1";
let egl: { E => long } = {};
let gles: { G => long } = {};
type WindowsGL = { context: wgl.Context, functions: { G => long } };
let contexts: { long => WindowsGL } = {};
// One private VAO per active stream, indexed both ways so neither buffer
// can outlive its owner through an attachment. Names are context-local.
type BatchArray = { mesh: long, vao: long };
type BatchCache = { streams: { long => BatchArray }, meshes: { long => { long } } };
let batch_caches: { long => BatchCache } = {};
let loaded = false;
let args: [long; 10] = [0; 10];

def extension(name: str) -> long { dl.call1(egl[E.GetProcAddress]!, dl.cstr(name)) }

def load() -> Result<void, Error> {
    if loaded { return; }
    if target.os != "linux" || target.arch != "x64" || !dl.ready() {
        fail err("unsupported", "GLES 3 requires the Linux x64 shared library loader")
    }
    for entry in E.cases {
        let name = "egl" + entry.name();
        let p = dl.sym(EGL, name);
        if !p { fail err("unsupported", "missing EGL entry point: " + name) }
        egl[entry] = p;
    }
    for entry in G.cases {
        let name = "gl" + entry.name();
        let p = dl.sym("libGLESv2.so.2", name);
        if !p { p = extension(name); }
        if !p { fail err("unsupported", "missing GLES 3 entry point: " + name) }
        gles[entry] = p;
    }
    loaded = true;
}

def gl(op: G, a = 0, b = 0, c = 0, d = 0, e = 0, f = 0) -> long {
    args[0] = a; args[1] = b; args[2] = c;
    args[3] = d; args[4] = e; args[5] = f;
    dl.call(gles[op]!, &args[0], 6) & 0xffffffff
}

def text_at(p: long, limit: long) -> str {
    if !p { return "" }
    let data: [byte] = [];
    for i in 0..limit {
        let q: *byte = ptr_from(p + i);
        if !*q { break }
        data += *q;
    }
    from_bytes(data)
}

def integer(key: long) -> long {
    let out: [i32; 1] = [0];
    gl(G.GetIntegerv, key, ptr_addr(&out[0]));
    out[0] as long
}

def gen(op: G) -> long {
    let name: [u32; 1] = [0];
    gl(op, 1, ptr_addr(&name[0]));
    name[0] as long
}

def drop(op: G, name: long) -> void {
    let one: [u32; 1] = [name as u32];
    gl(op, 1, ptr_addr(&one[0]));
}

// ----- Contexts and window surfaces -----

// eglInitialize is not reference counted. A display can back several devices.
let users: { long => long } = {};

def egl_error(action: str) -> Error {
    let code = dl.call0(egl[E.GetError]!) & 0xffffffff;
    if code == 0x300e { return err("lost", action + ": EGL context lost") }
    err("egl", f"{action}: EGL error {code}")
}

/** Release every outstanding GPU object on this device, including objects
still referenced from Y. May be called again. Windows are not owned. */
def (d: Device) close() -> void {
    if d.closed { return; }
    d.closed = true;
    d.live_targets = 0;
    if d.context { batch_caches.remove(d.context); }
    if target.os == "windows" {
        for surface in d.surfaces { discard_surface(d, surface); }
        wgl.close(contexts.remove(d.context)!.context);
    } else if d.vulkan {
        vk.close(drivers.remove(d.vulkan)!);
        d.vulkan = 0;
    } else { close_egl(d); }
    if target.os != "windows" {
        if let some(w) = d.owner { w.release_display(); }
    }
    d.surfaces = [];
    d.owner = none;
    d.display = 0;
    d.context = 0;
    d.pbuffer = 0;
}

def close_egl(d: Device) -> void {
    let display = d.display;
    if d.context && dl.call0(egl[E.GetCurrentContext]!) == d.context {
        dl.call4(egl[E.MakeCurrent]!, display, 0, 0, 0);
    }
    for surface in d.surfaces { discard_surface(d, surface); }
    if d.pbuffer { dl.call2(egl[E.DestroySurface]!, display, d.pbuffer); }
    if d.context { dl.call2(egl[E.DestroyContext]!, display, d.context); }
    let n = users[display]!;
    if n == 1 { users.remove(display); dl.call1(egl[E.Terminate]!, display); }
    else { users[display] = n - 1; }
}

def check(d: Device, action: str) -> Result<void, Error> {
    let code = gl(G.GetError);
    if code == 0 { return; }
    // Drain errors from a failed group before trying the next operation.
    let lost = code == 0x0507;
    for i in 0..16 {
        let next = gl(G.GetError);
        if !next { break }
        if next == 0x0507 { lost = true; }
    }
    if lost { d.close(); fail err("lost", "GLES context lost") }
    let reason = match code {
        0x0500 => "invalid enum", 0x0501 => "invalid value", 0x0502 => "invalid operation",
        0x0505 => "out of memory", 0x0506 => "invalid framebuffer", _ => "unknown error"
    };
    fail err("gles", f"{action}: GLES {reason} ({code})")
}

def use_surface(d: Device, surface: long) -> Result<void, Error> {
    if target.os == "windows" {
        if let { error: e } = wgl.bind(d.context, surface) {
            // A sibling may be on an incompatible adapter. Only a failure
            // on our own hidden drawable invalidates the whole device.
            if surface == d.pbuffer { d.close(); }
            fail e
        }
        gles = contexts[d.context]!.functions;
    } else if !(dl.call4(egl[E.MakeCurrent]!, d.display, surface, surface, d.context) & 0xffffffff) {
        let error = egl_error("eglMakeCurrent");
        d.close();
        fail error
    }
}

/** Select this device on its opening thread. Normally implicit; useful for
integrations that release additional GLES state before closing the device. */
def (d: Device) make_current() -> Result<void, Error> {
    if d.closed { fail err("closed", "graphics device closed") }
    if d.vulkan { return; }
    let current = target.os == "windows" ? wgl.current() : dl.call0(egl[E.GetCurrentContext]!);
    if current != d.context { try use_surface(d, d.pbuffer); }
}

def choose(d: Device) -> Result<long, Error> {
    // Require pbuffer + (for X11) window support, ES3, RGB888. Offscreen
    // depth lives in our own FBOs, never in the default framebuffer.
    let want: [i32; 11] = [0x3033, 1, 0x3040, 0x40, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3038];
    if d.native { want[1] = 5; }
    let configs: [long; 256] = [0; 256];
    let count: [i32; 1] = [0];
    args[0] = d.display; args[1] = ptr_addr(&want[0]); args[2] = ptr_addr(&configs[0]);
    args[3] = len(configs); args[4] = ptr_addr(&count[0]);
    if !(dl.call(egl[E.ChooseConfig]!, &args[0], 5) & 0xffffffff) { fail egl_error("eglChooseConfig") }
    def attribute(cfg: long, key: long) -> long {
        let value: [i32; 1] = [0];
        if !(dl.call4(egl[E.GetConfigAttrib]!, d.display, cfg, key, ptr_addr(&value[0])) & 0xffffffff) { return -1 }
        value[0] as long
    }
    // Prefer selectable intervals, then synchronized-only configurations.
    // eglSwapInterval silently clamps to these EGLConfig limits.
    let selected = 0;
    let best = -1;
    for i in 0..count[0] as long {
        let cfg = configs[i];
        if !d.native { return cfg }
        if attribute(cfg, 0x302e) != d.visual || attribute(cfg, 0x3032) != 0 { continue }
        let low = attribute(cfg, 0x303b);  // EGL_MIN_SWAP_INTERVAL
        let high = attribute(cfg, 0x303c); // EGL_MAX_SWAP_INTERVAL
        if low < 0 || high < low { continue }
        let rank = !high ? 0 : low ? 1 : 2;
        if rank <= best { continue }
        best = rank;
        selected = cfg;
        d.min_interval = low;
        d.max_interval = high;
        if rank == 2 { break }
    }
    if selected { return selected }
    fail err("unsupported", "no matching EGL RGB8 GLES 3 configuration")
}

def setup(d: Device) -> Result<void, Error> {
    if !(dl.call1(egl[E.BindAPI]!, 0x30a0) & 0xffffffff) { fail egl_error("eglBindAPI GLES") }
    d.config = try choose(d);
    let ver: [i32; 3] = [0x3098, 3, 0x3038];
    d.context = dl.call4(egl[E.CreateContext]!, d.display, d.config, 0, ptr_addr(&ver[0]));
    if !d.context { fail egl_error("eglCreateContext GLES 3") }
    let size: [i32; 5] = [0x3057, 1, 0x3056, 1, 0x3038];
    d.pbuffer = dl.call3(egl[E.CreatePbufferSurface]!, d.display, d.config, ptr_addr(&size[0]));
    if !d.pbuffer { fail egl_error("eglCreatePbufferSurface") }
    try use_surface(d, d.pbuffer);
    let major = integer(0x821b);
    if major < 3 { fail err("unsupported", "GLES 3 or later required") }
    // ES 3.0 can sample RGBA32F; rendering to it needs ES 3.2 or the extension.
    d.float_color = major > 3 || integer(0x821c) >= 2 || gl_extension("GL_EXT_color_buffer_float");
    try limits(d);
}

def limits(d: Device) -> Result<void, Error> {
    d.vendor = text_at(dl.call1(gles[G.GetString]!, 0x1f00), 1024);
    d.driver = text_at(dl.call1(gles[G.GetString]!, 0x1f01), 1024);
    let label = d.driver.lower();
    d.software = "llvmpipe" in label || "softpipe" in label || "swiftshader" in label || "software rasterizer" in label;
    d.version = text_at(dl.call1(gles[G.GetString]!, 0x1f02), 1024);
    d.driver_version = d.version; // GLES exposes the driver suffix in GL_VERSION.
    let viewport: [i32; 2] = [0; 2];
    gl(G.GetIntegerv, 0xd3a, ptr_addr(&viewport[0]));
    d.max_size = min(min(integer(0xd33), integer(0x84e8)), min(viewport[0] as long, viewport[1] as long));
    d.max_attributes = integer(0x8869);
    d.max_textures = integer(0x8872);
    try check(d, "query GLES limits");
    batch_caches[d.context] = { streams: {}, meshes: {} };
}

def device(backend: str, owner: window.Window?) -> Device {
    let d: Device = {
        backend, driver: "", version: "", max_size: 0, max_attributes: 0, max_textures: 0,
        adapter: -1, vendor: "", device_id: 0, driver_version: "",
        readbacks: 0, draws: 0, uploads: 0, allocations: 0, copies: 0, presents: 0,
        live_targets: 0, serial: 0, software: false, float_color: false, vulkan: 0,
        closed: false, display: 0, config: 0, context: 0, pbuffer: 0, owner, native: 0, visual: 0,
        min_interval: 0, max_interval: 0, surfaces: [], gpu_us: 0, refresh_us: 0
    };
    if let some(w) = owner {
        if target.os == "windows" { d.native = w.native_handle(); }
        else {
            w.retain_display();
            d.native = w.x_display();
            d.visual = w.visual_id();
        }
    }
    d
}

def candidate(display: long, owner: window.Window?) -> Result<Device, Error> {
    if !display { fail egl_error("eglGetPlatformDisplay") }
    let n = users[display] ?? 0;
    if !n && !(dl.call3(egl[E.Initialize]!, display, 0, 0) & 0xffffffff) { fail egl_error("eglInitialize") }
    users[display] = n + 1;
    let d = device("gles", owner);
    d.display = display;
    if let { error: e } = setup(d) { d.close(); fail e }
    d
}

def gles_platform() -> Result<long, Error> {
    try load();
    let platform = dl.sym(EGL, "eglGetPlatformDisplay");
    if !platform { platform = extension("eglGetPlatformDisplayEXT"); }
    if !platform { fail err("unsupported", "gles: EGL platform displays unavailable") }
    platform
}

def egl_devices() -> [long] {
    let query = extension("eglQueryDevicesEXT");
    let devices: [long; 32] = [0; 32];
    let count: [i32; 1] = [0];
    if query && (dl.call3(query, len(devices), ptr_addr(&devices[0]), ptr_addr(&count[0])) & 0xffffffff) {
        return devices[:count[0] as long]
    };
    []
}

def open_gles(w: window.Window?, require: str, adapter = -1) -> Result<Device, Error> {
    if target.os == "windows" { open_wgl(w, require) }
    else { open_egl(w, require, adapter) }
}

def open_egl(w: window.Window?, require: str, adapter: long) -> Result<Device, Error> {
    let platform = try gles_platform();
    if let some(win) = w {
        if !win.x_display() || !win.visual_id() { fail err("unsupported", "gles: expected an X11 window") }
        let d = try candidate(dl.call3(platform, 0x31d5, win.x_display(), 0), w);
        if require == "present" {
            if let { error: e } = window_surface(d, win) { d.close(); fail e }
        }
        return d
    }
    let devices = egl_devices();
    if adapter >= len(devices) { fail err("adapter", "EGL device index out of range") }
    let rejected = "";
    let cpu: Device? = none;
    for i in 0..len(devices) {
        if adapter >= 0 && adapter != i { continue }
        let result = candidate(dl.call3(platform, 0x313f, devices[i], 0), none);
        if let { value: dev } = result {
            dev.adapter = i;
            if adapter >= 0 { return dev }
            if dev.software {
                if cpu { dev.close(); } else { cpu = some(dev); }
                continue
            }
            if let some(old) = cpu { old.close(); }
            return dev
        }
        if let { error: e } = result {
            if adapter >= 0 { fail e }
            rejected += f"device {i}: {e.message}; ";
        }
    }
    if let some(dev) = cpu { try dev.make_current(); return dev }
    let fallback = try candidate(dl.call3(platform, 0x31dd, 0, 0), none) catch e => {
        fail err("unsupported", "gles: " + rejected + "surfaceless: " + e.message)
    };
    fallback
}

// Desktop OpenGL 4.3 incorporates ARB_ES3_compatibility. Older ICDs may
// advertise it separately. In both cases send #version 300 es unchanged.
def es3() -> bool {
    let major = integer(0x821b);
    if major > 4 || major == 4 && integer(0x821c) >= 3 { return true }
    major >= 3 && gl_extension("GL_ARB_ES3_compatibility")
}

def gl_extension(name: str) -> bool {
    let item = target.os == "windows" ? wgl.symbol("glGetStringi") : dl.sym("libGLESv2.so.2", "glGetStringi");
    if !item { return false }
    for i in 0..integer(0x821d) {
        if text_at(dl.call2(item, 0x1f03, i), 128) == name { return true }
    }
    false
}

def open_wgl(w: window.Window?, require: str) -> Result<Device, Error> {
    let c = try wgl.open();
    let d = device("gles", w);
    d.display = c.hwnd;
    d.pbuffer = c.dc;
    d.config = c.format;
    d.context = c.rc;
    d.min_interval = c.set_interval ? 0 : 1;
    d.max_interval = 1;
    gles = {};
    contexts[c.rc] = { context: c, functions: gles };
    // Diagnose a machine with only the generic Windows 1.1 implementation
    // separately from a modern driver missing a required entry point.
    gles[G.GetIntegerv] = wgl.symbol("glGetIntegerv");
    if !gles[G.GetIntegerv]! || !es3() {
        d.close();
        fail err("unsupported", "WGL requires OpenGL 4.3 or ARB_ES3_compatibility")
    }
    for entry in G.cases {
        if entry == G.GetIntegerv { continue }
        let name = "gl" + entry.name();
        let address = wgl.symbol(name);
        if !address { d.close(); fail err("unsupported", "missing WGL driver entry point: " + name) }
        gles[entry] = address;
    }
    d.float_color = true; // RGBA32F is color-renderable in desktop GL 3.0+.
    if let { error: e } = limits(d) { d.close(); fail e }
    if require == "present" {
        if let { error: e } = window_surface(d, w!) { d.close(); fail e }
    }
    d
}

def open_vulkan(w: window.Window?, adapter: long) -> Result<Device, Error> {
    if target.os == "windows" { fail err("unsupported", "Vulkan unavailable on Windows; use gles") }
    else { vulkan_device(w, adapter) }
}

def vulkan_device(w: window.Window?, adapter: long) -> Result<Device, Error> {
    let v = try vk.open(w, adapter);
    let d = device("vulkan", w);
    d.vulkan = next_driver++;
    drivers[d.vulkan] = v;
    d.driver = v.driver;
    d.version = v.version;
    d.adapter = v.adapter;
    d.vendor = v.vendor;
    d.device_id = v.device_id;
    d.driver_version = v.driver_version;
    d.software = v.software;
    d.float_color = v.rgba32f.load != 0;
    d.max_size = v.max_size;
    d.max_attributes = v.max_attributes;
    d.max_textures = v.max_textures;
    d
}

// Prefer an accelerated native ES context when available. In particular
// X11 and remote desktops may advertise ES but only via a software driver.
// Keep that context alive as a fallback while probing Vulkan's ranked GPUs.
def automatic(w: window.Window?, require: str) -> Result<Device, Error> {
    let gl_result = open_gles(w, require);
    if let { value: d } = gl_result {
        if !d.software { return d }
        if let { value: other } = open_vulkan(w, -1) {
            if !other.software { d.close(); return other }
            other.close();
        }
        return d
    }
    let driver = try open_vulkan(w, -1) catch e => {
        if let { error: first } = gl_result { fail err("unsupported", first.message + "; " + e.message) }
        fail e
    };
    driver
}

// ----- Opt-in measured selection -----

/** Supply a representative workload and its renderer revision. Persist
cache yourself between launches. Report describes the most recent open. */
type Profile = {
    workload: str, renderer: str, run: (Probe) -> Result<void, Error>, cache: str, report: str
};
def new Profile(workload: str, renderer: str, run: (Probe) -> Result<void, Error>, cache = "") {
    { workload, renderer, run, cache, report: "" }
}

/** The device is borrowed only during the profile callback. Set up offscreen
resources here, call measure once, then close your resources before returning. */
type Probe = { device: Device, us: long };
type Rating = { backend: str, adapter: long, key: str, us: long };

/** Wait for previously submitted draws to complete without a readback.
Use at benchmark boundaries, not between dependent draws on the same device. */
def (d: Device) finish() -> Result<void, Error> {
    try d.make_current();
    if target.os == "linux" && d.vulkan { try vk.finish(drivers[d.vulkan]!); return; }
    try finish_gl(d);
}

def finish_gl(d: Device) -> Result<void, Error> {
    gl(G.Finish);
    try check(d, "finish workload");
}

/** Frame 0 warms up; the median of frames 1–3 includes GPU completion,
without a readback. Submit identical work on every candidate. */
def (probe: Probe) measure(frame: (long) -> Result<void, Error>) -> Result<void, Error> {
    if probe.us { fail err("profile", "measure only once per probe") }
    probe.us = -1;
    let times: [long] = [];
    for i in 0..4 {
        let start = clock_us();
        try frame(i);
        try probe.device.finish();
        if i { times += max(1, clock_us() - start); }
    }
    times.sort((a, b) => a - b);
    probe.us = times[1];
}

// One line per candidate, with an exact, versioned key and a decimal time.
def profile_key(p: Profile, d: Device) -> str {
    let display = target.os == "windows" ? (d.native ? "win32" : "wgl-headless") : (d.native ? "x11" : "headless");
    let fields = ["gfx-1", p.workload, p.renderer, display,
        d.backend, d.adapter as str, d.vendor, d.device_id as str, d.driver, d.driver_version, d.version];
    let key = "";
    for s in fields {
        key += s.replace("%", "%25").replace("\t", "%09").replace("\r", "%0D").replace("\n", "%0A") + "\t";
    }
    key
}

def eligible(d: Device, require: str) -> Result<Device, Error> {
    if require == "hardware" && d.software { d.close(); fail err("unsupported", "no hardware renderer available") }
    d
}

def measured(w: window.Window?, require: str, p: Profile) -> Result<Device, Error> {
    if !p.workload || !p.renderer { fail err("profile", "expected workload and renderer revisions") }
    // Treat oversized or malformed caller-supplied data as cache misses.
    let cached = len(p.cache) <= 1048576 ? p.cache.lines() : [];
    let ratings: [Rating] = [];
    let opened = 0;

    def start(backend: str, adapter: long) -> Result<Device, Error> {
        if let some(win) = w { if !win.alive() { fail err("closed", "window closed") } }
        let d = try (backend == "gles" ? open_gles(w, w ? "present" : require, adapter) : open_vulkan(w, adapter));
        eligible(d, require)
    }

    // Never leave two devices competing for a window's native drawable.
    // Even the winner is reopened with clean state and no probe resources.
    def trial(backend: str, adapter: long) -> void {
        let label = f"{backend}[{adapter}]";
        let d = try start(backend, adapter) catch e => { p.report += f"{label}: {e.message}\n"; return; };
        defer d.close();
        opened++;
        let key = profile_key(p, d);
        for row in cached {
            if !row.starts_with(key) { continue }
            let text = row[len(key):];
            let us = (text to long) ?? 0;
            if us <= 0 || us > 60000000 || text != (us as str) { continue }
            ratings += { backend, adapter: d.adapter, key, us };
            p.report += f"{label} {d.driver}: cached {us} us\n";
            return;
        }
        let probe: Probe = { device: d, us: 0 };
        if let { error: e } = p.run(probe) { p.report += f"{label}: {e.message}\n"; return; }
        if probe.us <= 0 || d.closed { p.report += f"{label}: incomplete probe or device closed\n"; return; }
        ratings += { backend, adapter: d.adapter, key, us: probe.us };
        p.report += f"{label} {d.driver}: measured {probe.us} us\n";
    }

    if target.os == "windows" { trial("gles", -1); }
    else {
        if !w && gles_platform() is Ok<long> {
            for i in 0..len(egl_devices()) { trial("gles", i); }
        }
        if !opened { trial("gles", -1); } // X11 or surfaceless fallback
        match vk.indices(w != none) {
            { value: indices } => { for i in indices { trial("vulkan", i); } },
            { error: e } => { p.report += f"vulkan: {e.message}\n"; }
        }
    }
    ratings.sort((a, b) => a.us - b.us);
    for i in 0..len(ratings) {
        let r = ratings[i];
        let label = f"{r.backend}[{r.adapter}]";
        let d = try start(r.backend, r.adapter) catch e => { p.report += f"{label} reopen: {e.message}\n"; continue };
        if profile_key(p, d) != r.key {
            d.close();
            p.report += f"{label}: device changed on reopen\n";
            continue
        }
        p.cache = join(ratings[i:].map(row => row.key + (row.us as str)), "\n");
        p.report += f"selected {label}";
        return d
    }
    fail err(opened ? "profile" : "unsupported", "no usable graphics candidate: " + p.report)
}

/** Open a thread-affine device. Backend: auto (honors GFX_BACKEND), gles
or vulkan. An explicit adapter selects a Vulkan loader index, without fallback.
Require one of rgba8, depth24, sample_depth, indexed, instancing, sampling,
hardware or present. A live window allows presentation via X11 or Win32.
Only unpinned auto selection uses an optional workload profile. */
def open(w?: window.Window, backend = "auto", require = "", adapter = -1, profile?: Profile) -> Result<Device, Error> {
    if let some(p) = profile { p.report = ""; }
    if backend == "auto" { backend = adapter >= 0 ? "vulkan" : (env.get("GFX_BACKEND") ?? "auto"); }
    if !(backend in ["auto", "gles", "vulkan"]) { fail err("backend", "unsupported backend: " + backend + "; expected auto, gles or vulkan") }
    if adapter < -1 || adapter >= 0 && backend != "vulkan" { fail err("adapter", "adapter requires a nonnegative Vulkan device index") }
    if !(require in ["", "rgba8", "depth24", "sample_depth", "indexed", "instancing", "sampling", "hardware", "present"]) {
        fail err("unsupported", backend + ": unsupported feature: " + require)
    }
    if let some(win) = w {
        if !win.alive() { fail err("closed", "window closed") }
        if win.is_headless() { w = none; }
        else { try native_window(win); }
    }
    if require == "present" && !w { fail err("unsupported", "presentation requires a native window") }
    if let some(p) = profile {
        if backend == "auto" { return measured(w, require, p) }
        p.report = "pinned " + backend;
    }
    let d = try match backend {
        "gles" => open_gles(w, require),
        "vulkan" => open_vulkan(w, adapter),
        _ => target.os == "windows" ? open_gles(w, require) : automatic(w, require)
    };
    eligible(d, require)
}

def native_window(w: window.Window) -> Result<void, Error> {
    if target.os == "windows" {
        if !w.native_handle() { fail err("unsupported", "expected a Win32 window") }
    } else if !w.x_display() || !w.visual_id() { fail err("unsupported", "expected an X11 window") }
}

/** Number of presentation surfaces currently held by this device. */
def (d: Device) surface_count() -> long {
    if target.os == "linux" && d.vulkan { return len(drivers[d.vulkan]!.surfaces) }
    let n = 0;
    for s in d.surfaces { if s.handle { n++; } }
    n
}

// ----- Color and depth attachments -----

const TEXTURE = 0x0de1;
const FRAMEBUFFER = 0x8d40;
const RENDERBUFFER = 0x8d41;
const DEPTH24 = 0x81a6;
const DEPTH_ATTACHMENT = 0x8d00;
const RGBA = 0x1908;
const UBYTE = 0x1401;

def valid(t: Texture) -> Result<void, Error> {
    if t.closed || t.device.closed { fail err("closed", "texture or its device closed") }
}

def valid_target(t: Texture, rgba8 = false) -> Result<void, Error> {
    try valid(t);
    if t.depth_only { fail err("usage", "a depth view is sampler-only") }
    if rgba8 && t.float_color { fail err("usage", "operation requires an RGBA8 target") }
}

// A view has no ownership of the native attachment. Keep one live handle on
// the parent so repeated depth_view calls allocate nothing and resize can
// update the same record without retaining every previously closed view.
def sync_depth(t: Texture) -> void {
    if let some(z) = t.depth_sampler {
        if z.closed { t.depth_sampler = none; return; }
        z.name = t.depth;
        z.w = t.w;
        z.h = t.h;
        z.revision = t.depth_revision;
    }
}

def written(t: Texture, depth = false) -> void {
    // Distinct revisions let a cache distinguish color from depth even if
    // both attachments changed in one submission.
    if depth && t.sample_depth {
        t.device.serial++;
        t.depth_revision = t.device.serial;
        sync_depth(t);
    }
    t.device.serial++;
    t.revision = t.device.serial;
}

/** Borrow the nearest-filtered, non-comparing depth attachment. Read the red
channel of a sampler2D; values are window depth in [0, 1], not eye distance.
The view follows resize. Closing it invalidates its aliases, not the parent;
another call borrows a fresh handle. The parent must remain open. */
def (t: Texture) depth_view() -> Result<Texture, Error> {
    try valid_target(t);
    if !t.sample_depth { fail err("usage", "render_target requires sample_depth: true for a depth view") }
    if let some(z) = t.depth_sampler { if !z.closed { return z } }
    let view: Texture = {
        device: t.device, w: t.w, h: t.h, name: t.depth, fbo: 0, depth: 0, closed: false,
        revision: t.depth_revision, filtered: false, float_color: t.float_color, sample_depth: false, depth_only: true,
        depth_revision: 0, depth_sampler: none
    };
    t.depth_sampler = some(view);
    view
}

/** Borrow the native name for use in this device's current context only.
Invalidated by resize or close; prefer passing the Texture to draw. */
def (t: Texture) gles_name() -> Result<long, Error> {
    try valid(t);
    if t.device.vulkan { fail err("backend", "native GLES interop requires a GLES device") }
    try t.device.make_current();
    t.name
}

def release_attachments(t: Texture) -> void {
    if t.revision { t.device.live_targets--; }
    if target.os == "linux" && t.device.vulkan { vk.release_target(drivers[t.device.vulkan]!, t.name); return; }
    drop(G.DeleteFramebuffers, t.fbo);
    drop(t.sample_depth ? G.DeleteTextures : G.DeleteRenderbuffers, t.depth);
    drop(G.DeleteTextures, t.name);
}

/** Release a target and invalidate its depth view, or end only a borrow.
Already-submitted commands retain what they need. */
def (t: Texture) close() -> void {
    if t.closed { return; }
    t.closed = true;
    if let some(z) = t.depth_sampler {
        z.closed = true;
        z.name = 0;
        t.depth_sampler = none;
    }
    if !t.depth_only && t.device.make_current() is Ok<void> { release_attachments(t); }
    t.name = 0; t.fbo = 0; t.depth = 0;
}

def bind_target(t: Texture, write_depth = true) -> void {
    gl(G.BindFramebuffer, FRAMEBUFFER, t.fbo);
    gl(G.Viewport, 0, 0, t.w, t.h);
    gl(G.Disable, 0x0c11); // scissor
    gl(G.ColorMask, 1, 1, 1, 1);
    gl(G.DepthMask, write_depth ? 1 : 0);
}

/** Clear the whole target to 0xAARRGGBB and depth 1. On GLES leaves the
framebuffer and viewport selected for a same-context GPU producer. */
def (t: Texture) clear(color_value: Color = 0) -> Result<void, Error> {
    try valid_target(t);
    if target.os == "linux" && t.device.vulkan { try vk.clear(drivers[t.device.vulkan]!, t.name, color_value); }
    else { try clear_gl(t, color_value); }
    written(t, true);
}

def clear_gl(t: Texture, color_value: Color) -> Result<void, Error> {
    try t.device.make_current();
    bind_target(t);
    let rgba: [f32; 4] = [
        color.red(color_value) as f32 / 255.0f, color.green(color_value) as f32 / 255.0f,
        color.blue(color_value) as f32 / 255.0f, color.alpha(color_value) as f32 / 255.0f
    ];
    let depth: [f32; 1] = [1.0f];
    gl(G.ClearBufferfv, 0x1800, 0, ptr_addr(&rgba[0]));
    gl(G.ClearBufferfv, 0x1801, 0, ptr_addr(&depth[0]));
    try check(t.device, "clear");
}

def dimensions(d: Device, w: long, h: long) -> Result<void, Error> {
    if d.closed { fail err("closed", "graphics device closed") }
    if w <= 0 || h <= 0 || w > d.max_size || h > d.max_size || w > img.MAX_PIXELS / h {
        fail err("size", f"invalid target size {w}x{h}; max side {d.max_size}, max pixels {img.MAX_PIXELS}")
    }
}

def storage(name: long, format: long, w: long, h: long) -> void {
    gl(G.BindTexture, TEXTURE, name);
    gl(G.TexParameteri, TEXTURE, 0x2801, 0x2600);
    gl(G.TexParameteri, TEXTURE, 0x2800, 0x2600);
    gl(G.TexParameteri, TEXTURE, 0x2802, 0x812f);
    gl(G.TexParameteri, TEXTURE, 0x2803, 0x812f);
    if format == DEPTH24 { gl(G.TexParameteri, TEXTURE, 0x884c, 0); } // COMPARE_MODE = NONE
    gl(G.TexStorage2D, TEXTURE, 1, format, w, h);
}

/** Allocate a transparent, nearest-filtered clamp-to-edge texture and depth.
Set sample_depth to expose the depth attachment to subsequent shader passes.
Float_color requests RGBA32F instead of RGBA8. These intermediate targets
support clear, draws without blending and nearest sampling, not transfers. */
def (d: Device) render_target(w: long, h: long, sample_depth = false, float_color = false) -> Result<Texture, Error> {
    try dimensions(d, w, h);
    if float_color && !d.float_color { fail err("unsupported", "RGBA32F render targets unavailable") }
    let t: Texture = {
        device: d, w, h, name: 0, fbo: 0, depth: 0, closed: false,
        revision: 0, filtered: false, float_color, sample_depth, depth_only: false, depth_revision: 0, depth_sampler: none
    };
    if target.os == "linux" && d.vulkan {
        t.name = try vk.create_target(drivers[d.vulkan]!, w, h, float_color);
        t.depth = -t.name;
        written(t, true);
    } else { try target_gl(t); }
    d.allocations++;
    d.live_targets++;
    t
}

def target_gl(t: Texture) -> Result<void, Error> {
    let d = t.device;
    try d.make_current();
    let w = t.w;
    let h = t.h;
    let sample_depth = t.sample_depth;
    t.name = gen(G.GenTextures);
    t.fbo = gen(G.GenFramebuffers);
    t.depth = gen(sample_depth ? G.GenTextures : G.GenRenderbuffers);
    gl(G.ActiveTexture, 0x84c0);
    storage(t.name, t.float_color ? 0x8814 : 0x8058, w, h); // RGBA32F or RGBA8
    gl(G.BindFramebuffer, FRAMEBUFFER, t.fbo);
    gl(G.FramebufferTexture2D, FRAMEBUFFER, 0x8ce0, TEXTURE, t.name, 0);
    if sample_depth {
        storage(t.depth, DEPTH24, w, h);
        gl(G.FramebufferTexture2D, FRAMEBUFFER, DEPTH_ATTACHMENT, TEXTURE, t.depth, 0);
    } else {
        gl(G.BindRenderbuffer, RENDERBUFFER, t.depth);
        gl(G.RenderbufferStorage, RENDERBUFFER, DEPTH24, w, h);
        gl(G.FramebufferRenderbuffer, FRAMEBUFFER, DEPTH_ATTACHMENT, RENDERBUFFER, t.depth);
    }
    let status = gl(G.CheckFramebufferStatus, FRAMEBUFFER);
    if let { error: e } = check(d, "allocate color + depth24") { t.close(); fail e }
    if status != 0x8cd5 {
        t.close();
        fail err(t.float_color ? "unsupported" : "framebuffer", f"incomplete framebuffer: {status}")
    }
    if let { error: e } = t.clear() { t.close(); fail e }
}

/** Choose bilinear (true, RGBA8 only) or nearest (false) texture sampling. */
def (t: Texture) linear(enabled = true) -> Result<void, Error> {
    try valid_target(t, rgba8: enabled);
    if t.filtered == enabled { return; }
    if target.os == "linux" && t.device.vulkan { vk.linear(drivers[t.device.vulkan]!, t.name, enabled); }
    else { try filter_gl(t, enabled); }
    t.filtered = enabled;
    written(t);
}

def filter_gl(t: Texture, enabled: bool) -> Result<void, Error> {
    try t.device.make_current();
    gl(G.ActiveTexture, 0x84c0);
    gl(G.BindTexture, TEXTURE, t.name);
    let mode = enabled ? 0x2601 : 0x2600;
    gl(G.TexParameteri, TEXTURE, 0x2801, mode);
    gl(G.TexParameteri, TEXTURE, 0x2800, mode);
    try check(t.device, "set texture filter");
}

/** Reallocate and clear only on a size change. Failure leaves the old target
intact. Aliases follow the resize. */
def (t: Texture) resize(w: long, h: long) -> Result<void, Error> {
    try valid_target(t);
    if w == t.w && h == t.h { return; }
    let fresh = try t.device.render_target(w, h, t.sample_depth, t.float_color);
    if let { error: e } = fresh.linear(t.filtered) { fresh.close(); fail e }
    release_attachments(t);
    t.w = w; t.h = h; t.fbo = fresh.fbo; t.depth = fresh.depth; t.name = fresh.name;
    t.revision = fresh.revision;
    t.depth_revision = fresh.depth_revision;
    sync_depth(t);
}

// Keep the owning image borrowed for the whole call. An integer address in
// the native argument block does not extend a temporary's lifetime.
def send_pixels(im: img.Image, x: long, y: long) -> void {
    args[0] = TEXTURE; args[1] = 0; args[2] = x; args[3] = y; args[4] = im.w;
    args[5] = im.h; args[6] = RGBA; args[7] = UBYTE; args[8] = ptr_addr(&im.px[0]);
    dl.call(gles[G.TexSubImage2D]!, &args[0], 9);
}

/** Replace the color attachment with top-first RGBA pixels of the same size.
No references to the source image are retained. Depth is unchanged. */
def (t: Texture) upload(im: img.Image) -> Result<void, Error> {
    try valid_target(t, rgba8: true);
    if im.w != t.w || im.h != t.h { fail err("size", "expected matching RGBA image") }
    try t.upload_at(0, 0, im);
}

/** Update a rectangle without reallocating. x,y are in image pixels from
the top left, as in capture(). Depth and pixels outside the rectangle stay intact. */
def (t: Texture) upload_at(x: long, y: long, im: img.Image) -> Result<void, Error> {
    try valid_target(t, rgba8: true);
    if im.w <= 0 || im.h <= 0 || x < 0 || y < 0 || x > t.w - im.w || y > t.h - im.h || len(im.px) != im.w * im.h * 4 {
        fail err("size", "expected a nonempty RGBA image fitting the destination rectangle")
    }
    let bottom = t.h - y - im.h;
    if target.os == "linux" && t.device.vulkan { try vk.upload(drivers[t.device.vulkan]!, t.name, im, x, bottom); }
    else { try upload_gl(t, im, x, bottom); }
    written(t);
    t.device.uploads++;
}

def upload_gl(t: Texture, im: img.Image, x: long, y: long) -> Result<void, Error> {
    try t.device.make_current();
    gl(G.ActiveTexture, 0x84c0);
    gl(G.BindTexture, TEXTURE, t.name);
    gl(G.PixelStorei, 0xcf5, 1);
    send_pixels(im.flip_v(), x, y);
    try check(t.device, "texture upload");
}

/** Create and upload a sampleable image. */
def (d: Device) texture(im: img.Image) -> Result<Texture, Error> {
    try dimensions(d, im.w, im.h);
    if len(im.px) != im.w * im.h * 4 { fail err("size", "expected RGBA pixels") }
    let t = try d.render_target(im.w, im.h);
    if let { error: e } = t.upload(im) { t.close(); fail e }
    t
}

/** Explicitly wait for and read the current pixels into an independent,
top-first CPU image. No other operation reads framebuffer pixels. */
def (t: Texture) capture() -> Result<img.Image, Error> {
    try valid_target(t, rgba8: true);
    let im = try (target.os == "linux" && t.device.vulkan ? vk.capture(drivers[t.device.vulkan]!, t.name) : capture_gl(t));
    t.device.readbacks++;
    im
}

def capture_gl(t: Texture) -> Result<img.Image, Error> {
    try t.device.make_current();
    let im = img.create(t.w, t.h);
    gl(G.BindFramebuffer, FRAMEBUFFER, t.fbo);
    gl(G.PixelStorei, 0xd05, 1);
    args[0] = 0; args[1] = 0; args[2] = t.w; args[3] = t.h;
    args[4] = RGBA; args[5] = UBYTE; args[6] = ptr_addr(&im.px[0]);
    dl.call(gles[G.ReadPixels]!, &args[0], 7);
    try check(t.device, "capture");
    // Flip whole pixels in place rather than allocating a second image.
    let pixels: *u32 = ptr_from(ptr_addr(&im.px[0]));
    for y in 0..t.h / 2 {
        let a = pixels + y * t.w;
        let b = pixels + (t.h - 1 - y) * t.w;
        for x in 0..t.w {
            let tmp = *a;
            *a = *b;
            *b = tmp;
            a += 1; b += 1;
        }
    }
    im
}

def blit(src: Texture, dest: long, w: long, h: long, depth = false) -> Result<void, Error> {
    gl(G.Disable, 0x0c11);
    gl(G.BindFramebuffer, 0x8ca8, src.fbo);
    gl(G.BindFramebuffer, 0x8ca9, dest);
    args[0] = 0; args[1] = 0; args[2] = src.w; args[3] = src.h; args[4] = 0; args[5] = 0;
    args[6] = w; args[7] = h; args[8] = depth ? 0x4100 : 0x4000; args[9] = 0x2600;
    dl.call(gles[G.BlitFramebuffer]!, &args[0], 10);
    try check(src.device, depth ? "color and depth blit" : "color blit");
}

def source(dst: Texture, src: Texture) -> Result<void, Error> {
    try valid(src);
    if dst.device != src.device { fail err("device", "texture belongs to another device") }
    if dst.name == src.name || (dst.sample_depth && dst.depth == src.name) {
        fail err("feedback", "cannot sample an attachment of the current render target")
    }
}

/** GPU-only copy between equally sized RGBA8 targets. Include the depth attachment
with depth: true; otherwise only color changes. Neither target has to expose
a depth sampler. Borrowed depth views are not render targets. */
def (t: Texture) copy_from(src: Texture, depth = false) -> Result<void, Error> {
    try valid_target(t, rgba8: true);
    try source(t, src);
    if src.depth_only || src.float_color { fail err("usage", "copy requires an RGBA8 source") }
    if t.w != src.w || t.h != src.h { fail err("size", "copy requires matching sizes") }
    if target.os == "linux" && t.device.vulkan { try vk.copy(drivers[t.device.vulkan]!, t.name, src.name, depth); }
    else { try t.device.make_current(); try blit(src, t.fbo, t.w, t.h, depth); }
    written(t, depth);
    t.device.copies++;
}

def discard_surface(d: Device, s: Surface) -> void {
    if !s.handle { return; }
    // DestroyWindow already freed a closed window's private DC.
    if target.os == "windows" { wgl.release(s.win.native_handle(), s.handle); }
    else { dl.call2(egl[E.DestroySurface]!, d.display, s.handle); }
    s.handle = 0;
}

def surface_error(d: Device, s: Surface, error: Error) -> Error {
    if error.code == "lost" { d.close(); return error }
    if let { error: e } = use_surface(d, d.pbuffer) { return e }
    // Retry with a new drawable, but keep the last successful interval.
    discard_surface(d, s);
    error
}

def activate(d: Device, s: Surface) -> Result<void, Error> {
    if let { error: e } = use_surface(d, s.handle) {
        if !d.closed { discard_surface(d, s); }
        fail e
    }
}

def window_surface(d: Device, w: window.Window, enabled?: bool) -> Result<Surface, Error> {
    let found: Surface? = none;
    let i = len(d.surfaces);
    while i > 0 {
        i--;
        let entry = d.surfaces[i];
        if !entry.win.alive() {
            discard_surface(d, entry);
            d.surfaces.remove(i);
        } else if entry.win == w { found = some(entry); }
    }
    let s: Surface = found ?? { win: w, handle: 0, interval: 1 };
    if s.handle && enabled == none { return s }
    let interval = s.interval;
    if let some(on) = enabled { interval = on ? 1 : 0; }
    interval = clamp(interval, d.min_interval, d.max_interval);
    if s.handle && s.interval == interval { return s }
    if !s.handle {
        if target.os == "windows" { s.handle = try wgl.surface(w.native_handle(), d.config); }
        else {
            s.handle = dl.call4(egl[E.CreateWindowSurface]!, d.display, d.config, w.native_handle(), 0);
            if !s.handle { fail egl_error("eglCreateWindowSurface") }
        }
        if !found { d.surfaces += s; }
    }
    // The interval belongs to the current draw surface, not the context.
    try activate(d, s);
    if target.os == "windows" {
        if let { error: e } = wgl.interval(contexts[d.context]!.context, interval) { fail surface_error(d, s, e) }
    } else if !(dl.call2(egl[E.SwapInterval]!, d.display, interval) & 0xffffffff) {
        fail surface_error(d, s, egl_error("eglSwapInterval"))
    }
    try use_surface(d, d.pbuffer);
    s.interval = interval;
    s
}

def compatible(d: Device, w: window.Window) -> Result<void, Error> {
    if d.closed || !w.alive() { fail err("closed", "device or window closed") }
    if target.os == "windows" {
        if !d.native || !w.native_handle() { fail err("unsupported", "presentation requires a Win32 window and windowed device") }
    } else if !d.native || d.native != w.x_display() || d.visual != w.visual_id() {
        fail err("unsupported", "incompatible presentation display or visual")
    }
}

/** Set VSync on one compatible window, creating its surface if needed.
Returns the configured state, which can differ from enabled. Defaults to
synchronized presentation. Does not present a frame or change frame timers. */
def (d: Device) set_vsync(w: window.Window, enabled: bool) -> Result<bool, Error> {
    try compatible(d, w);
    if target.os == "linux" && d.vulkan { return vk.set_vsync(drivers[d.vulkan]!, w, enabled) }
    let s = try window_surface(d, w, enabled);
    s.interval > 0
}

/** Configured presentation synchronization, not a measurement of scanout.
None for a closed window or device, or if there is no active surface. */
def (d: Device) vsync(w: window.Window) -> bool? {
    if d.closed || !w.alive() { return none }
    if target.os == "linux" && d.vulkan {
        for s in drivers[d.vulkan]!.surfaces { if s.win == w && s.swap { return some(s.synchronized) } }
    } else {
        for s in d.surfaces { if s.win == w && s.handle { return some(s.interval > 0) } }
    }
    none
}

/** Scale the color attachment to a native window and swap. Neither the target
nor the window is consumed. A device opened headless cannot present. */
def (d: Device) present(t: Texture, w: window.Window) -> Result<void, Error> {
    try valid_target(t, rgba8: true);
    try compatible(d, w);
    if t.device != d { fail err("device", "texture belongs to another device") }
    if target.os == "linux" && d.vulkan { try vk.present(drivers[d.vulkan]!, t.name, w); }
    else { try present_gl(d, t, w); }
    d.presents++;
}

def present_gl(d: Device, t: Texture, w: window.Window) -> Result<void, Error> {
    let surface = try window_surface(d, w);
    try activate(d, surface);
    let copied = blit(t, 0, w.width(), w.height());
    if let { error: e } = copied {
        if !d.closed { try use_surface(d, d.pbuffer); }
        fail e
    }
    if target.os == "windows" {
        if let { error: e } = wgl.swap(surface.handle) { fail surface_error(d, surface, e) }
    } else if !(dl.call2(egl[E.SwapBuffers]!, d.display, surface.handle) & 0xffffffff) {
        fail surface_error(d, surface, egl_error("eglSwapBuffers"))
    }
    try use_surface(d, d.pbuffer);
}

// ----- Indexed geometry -----

def stride(d: Device, layout: [long]) -> Result<long, Error> {
    if d.closed { fail err("closed", "graphics device closed") }
    if !len(layout) || len(layout) > d.max_attributes { fail err("layout", "invalid vertex attribute count") }
    let n = 0;
    for width in layout {
        if width < 1 || width > 4 { fail err("layout", "each attribute requires 1 to 4 f32 components") }
        n += width;
    }
    n
}

const ARRAY_BUFFER = 0x8892;

// The VAO records the bound buffer, byte stride and offset for each location.
def attributes(layout: [long], step: long, first: long) -> void {
    let offset = 0;
    for i in 0..len(layout) {
        let location = first + i;
        gl(G.EnableVertexAttribArray, location);
        gl(G.VertexAttribPointer, location, layout[i], 0x1406, 0, 4 * step, offset);
        if first { gl(G.VertexAttribDivisor, location, 1); }
        offset += 4 * layout[i];
    }
}

def detach_stream(cache: BatchCache, vbo: long) -> void {
    if let some(a) = cache.streams.remove(vbo) {
        let streams = cache.meshes[a.mesh]!;
        streams.remove(vbo);
        if !len(streams) { cache.meshes.remove(a.mesh); }
        drop(G.DeleteVertexArrays, a.vao);
    }
}

/** Retire the VAO and both GPU buffers. */
def (m: Mesh) close() -> void {
    if m.closed { return; }
    m.closed = true;
    if target.os == "linux" && m.device.vulkan { vk.release_mesh(drivers[m.device.vulkan]!, m.vao); }
    else if m.device.make_current() is Ok<void> { release_mesh_gl(m); }
    m.vao = 0; m.vbo = 0; m.ebo = 0;
}

def release_mesh_gl(m: Mesh) -> void {
    let cache = batch_caches[m.device.context]!;
    if let some(streams) = cache.meshes.remove(m.vao) {
        for vbo in streams { drop(G.DeleteVertexArrays, cache.streams.remove(vbo)!.vao); }
    }
    drop(G.DeleteVertexArrays, m.vao);
    drop(G.DeleteBuffers, m.vbo);
    drop(G.DeleteBuffers, m.ebo);
}

/** Upload interleaved f32 vertices and triangle indices. Layout gives the
component count at each consecutive location, e.g. [3, 2] for vec3 + vec2. */
def (d: Device) mesh(vertices: [f32], indices: [long], layout: [long]) -> Result<Mesh, Error> {
    let step = try stride(d, layout);
    if !len(vertices) || len(vertices) % step != 0 || len(vertices) / step > 0xffffffff { fail err("layout", "incomplete or empty vertex buffer") }
    if !len(indices) || len(indices) % 3 != 0 || len(indices) > 0x7fffffff { fail err("index", "expected complete indexed triangles") }
    let elements: [u32] = [];
    for i in indices {
        if i < 0 || i >= len(vertices) / step { fail err("index", f"vertex index {i} out of range") }
        elements += i as u32;
    }
    if target.os == "linux" && d.vulkan {
        let vao = try vk.mesh(drivers[d.vulkan]!, vertices, elements);
        return { device: d, layout: layout[:], count: len(indices), vao, vbo: 0, ebo: 0, closed: false }
    }
    try mesh_gl(d, vertices, elements, layout, step)
}

def mesh_gl(d: Device, vertices: [f32], elements: [u32], layout: [long], step: long) -> Result<Mesh, Error> {
    try d.make_current();
    let m: Mesh = {
        device: d, layout: layout[:], count: len(elements), vao: gen(G.GenVertexArrays),
        vbo: gen(G.GenBuffers), ebo: gen(G.GenBuffers), closed: false
    };
    gl(G.BindVertexArray, m.vao);
    gl(G.BindBuffer, ARRAY_BUFFER, m.vbo);
    gl(G.BufferData, ARRAY_BUFFER, 4 * len(vertices), ptr_addr(&vertices[0]), 0x88e4);
    gl(G.BindBuffer, 0x8893, m.ebo);
    gl(G.BufferData, 0x8893, 4 * len(elements), ptr_addr(&elements[0]), 0x88e4);
    attributes(layout, step, 0);
    if let { error: e } = check(d, "upload indexed triangles") { m.close(); fail e }
    m
}

/** Retire this stream without affecting meshes or already-submitted draws. */
def (buf: Instances) close() -> void {
    if buf.closed { return; }
    buf.closed = true;
    if target.os == "linux" && buf.device.vulkan { vk.release_instances(drivers[buf.device.vulkan]!, buf.vbo); }
    else if buf.device.make_current() is Ok<void> { release_stream_gl(buf); }
    buf.vbo = 0; buf.count = 0; buf.capacity = 0;
}

def release_stream_gl(buf: Instances) -> void {
    detach_stream(batch_caches[buf.device.context]!, buf.vbo);
    drop(G.DeleteBuffers, buf.vbo);
}

def stream_gl(buf: Instances) -> Result<void, Error> {
    buf.vbo = gen(G.GenBuffers);
    try check(buf.device, "create instance buffer");
}

/** Create an empty per-instance stream. Its attributes follow the mesh's
attributes at consecutive shader locations. Each advances once per instance. */
def (d: Device) instances(layout: [long]) -> Result<Instances, Error> {
    let step = try stride(d, layout);
    // At least one vertex attribute must fit alongside this stream.
    if len(layout) >= d.max_attributes { fail err("layout", "no attribute location left for the mesh") }
    try d.make_current();
    let buf: Instances = { device: d, layout: layout[:], step, count: 0, capacity: 0, vbo: 0, closed: false };
    if target.os == "linux" && d.vulkan { buf.vbo = vk.instances(drivers[d.vulkan]!); }
    else if let { error: e } = stream_gl(buf) { buf.close(); fail e }
    buf
}

def valid_instances(buf: Instances) -> Result<void, Error> {
    if buf.closed || buf.device.closed { fail err("closed", "instance buffer or its device closed") }
}

/** Replace all records without retaining the input array. Reuse existing
GPU storage up to capacity. Empty data clears the count but keeps storage. */
def (buf: Instances) update(data: [f32]) -> Result<void, Error> {
    try valid_instances(buf);
    if len(data) % buf.step != 0 { fail err("layout", "incomplete instance record") }
    let count = len(data) / buf.step;
    if count > 0x7fffffff { fail err("size", "instance count exceeds draw limit") }
    if !count { buf.count = 0; return; }
    if target.os == "linux" && buf.device.vulkan { try vk.update(drivers[buf.device.vulkan]!, buf.vbo, data); }
    else { try update_gl(buf, data, count); }
    buf.capacity = max(buf.capacity, count);
    buf.count = count;
}

def update_gl(buf: Instances, data: [f32], count: long) -> Result<void, Error> {
    try buf.device.make_current();
    gl(G.BindBuffer, ARRAY_BUFFER, buf.vbo);
    if count > buf.capacity {
        gl(G.BufferData, ARRAY_BUFFER, 4 * len(data), ptr_addr(&data[0]), 0x88e8); // DYNAMIC_DRAW
    } else {
        gl(G.BufferSubData, ARRAY_BUFFER, 0, 4 * len(data), ptr_addr(&data[0]));
    }
    if let { error: e } = check(buf.device, "upload instance records") {
        // Driver allocation failure may invalidate the previous store.
        buf.count = 0; buf.capacity = 0;
        fail e
    }
}

// ----- Shader compilation and linked-stage reflection -----

def property(op: G, object: long, key: long) -> long {
    let out: [i32; 1] = [0];
    gl(op, object, key, ptr_addr(&out[0]));
    out[0] as long
}

def log_text(op: G, object: long) -> str {
    let log: [byte; 8192] = [0; 8192];
    gl(op, object, len(log), 0, ptr_addr(&log[0]));
    text_at(ptr_addr(&log[0]), len(log))
}

// Explicit length: shader sources need not fit in the loader's C-string ring.
def send_shader(shader: long, data: [byte]) -> void {
    let address: [long; 1] = [ptr_addr(&data[0])];
    let length: [i32; 1] = [len(data) as i32];
    gl(G.ShaderSource, shader, 1, ptr_addr(&address[0]), ptr_addr(&length[0]));
}

def compile(d: Device, stage: long, label: str, code: str) -> Result<long, Error> {
    if !len(code) || len(code) > 0x7fffffff { fail err("shader", label + ": empty or oversized shader") }
    let shader = gl(G.CreateShader, stage);
    if !shader { try check(d, label); fail err("shader", "cannot allocate " + label + " shader") }
    send_shader(shader, bytes(code));
    gl(G.CompileShader, shader);
    if !property(G.GetShaderiv, shader, 0x8b81) {
        let log = log_text(G.GetShaderInfoLog, shader);
        gl(G.DeleteShader, shader);
        try check(d, label);
        fail err("shader", label + ": " + log)
    }
    shader
}

/** Release the linked program. */
def (p: Pipeline) close() -> void {
    if p.closed { return; }
    p.closed = true;
    if target.os == "linux" && p.device.vulkan { vk.release_pipeline(drivers[p.device.vulkan]!, p.program); }
    else if p.device.make_current() is Ok<void> { release_program_gl(p); }
    p.program = 0;
}

def release_program_gl(p: Pipeline) -> void {
    if integer(0x8b8d) == p.program { gl(G.UseProgram, 0); }
    gl(G.DeleteProgram, p.program);
}

type Binding = { name: str, location: long, kind: long, count: long };

def reflect(program: long, i: long, attribute: bool) -> Binding {
    let name: [byte; 1024] = [0; 1024];
    let count: [i32; 1] = [0];
    let kind: [u32; 1] = [0];
    args[0] = program; args[1] = i; args[2] = len(name); args[3] = 0;
    args[4] = ptr_addr(&count[0]); args[5] = ptr_addr(&kind[0]); args[6] = ptr_addr(&name[0]);
    dl.call(gles[attribute ? G.GetActiveAttrib : G.GetActiveUniform]!, &args[0], 7);
    let location = gl(attribute ? G.GetAttribLocation : G.GetUniformLocation, program, ptr_addr(&name[0]));
    { name: text_at(ptr_addr(&name[0]), len(name)), location, kind: kind[0] as long, count: count[0] as long }
}

def validate(p: Pipeline, declared: bool) -> Result<void, Error> {
    for i in 0..property(G.GetProgramiv, p.program, 0x8b89) {
        let a = reflect(p.program, i, true);
        if a.name.starts_with("gl_") { continue }
        let width = a.kind == 0x1406 ? 1 : (a.kind >= 0x8b50 && a.kind <= 0x8b52 ? a.kind - 0x8b50 + 2 : 0);
        if !width || a.count != 1 { fail err("layout", f"unsupported vertex input {a.name}; use float or vec2/3/4") }
        if a.location < 0 || a.location >= len(p.layout) || p.layout[a.location] != width {
            fail err("layout", f"incompatible vertex input {a.name} at location {a.location}; expected {width} f32 components")
        }
    }
    gl(G.UseProgram, p.program);
    let highest = -1;
    for i in 0..property(G.GetProgramiv, p.program, 0x8b86) {
        let u = reflect(p.program, i, false);
        if u.location == 0xffffffff { fail err("uniform", "unsupported binding: " + u.name) }
        if (u.name == "u_data[0]" || u.name == "u_data") && u.kind == 0x8b52 {
            p.data_location = u.location;
            p.vectors = u.count;
            p.active_vectors = u.count;
        } else if u.kind == 0x8b5e && u.count == 1 && u.name.starts_with("u_texture") {
            let index = (u.name[9:] to long) ?? -1;
            if index < 0 || index >= p.device.max_textures || u.name != f"u_texture{index}" { fail err("uniform", "invalid sampler: " + u.name) }
            gl(G.Uniform1i, u.location, index);
            highest = max(highest, index);
            p.samplers++;
        } else { fail err("uniform", "unsupported uniform: " + u.name) }
    }
    // A checked stage pair already specifies its complete binding layout.
    // GL may drop *any* unused slot, not just trailing ones. Keep the
    // highest active index for raster's bounds check. Raw pipeline() has
    // no declared layout, so it still requires dense active bindings.
    if declared { p.samplers = highest + 1 }
    else if highest + 1 != p.samplers { fail err("uniform", "active samplers must start at u_texture0 without gaps") }
    try check(p.device, "reflect pipeline");
}

def release_shader(d: Device, name: long) -> void {
    if !d.closed { gl(G.DeleteShader, name); }
}

// Both native APIs consume the same f32 bits. Narrow once at link time;
// reject non-finite values and silent underflow, and turn either zero off.
def bias_units(depth: bool, units: float) -> Result<long, Error> {
    if units == 0.0 { return 0 }
    if !depth { fail err("usage", "depth_bias requires depth testing") }
    let value: [f32; 1] = [units as f32];
    let word: *u32 = ptr_from(ptr_addr(&value[0]));
    let bits = *word as long;
    let magnitude = bits & 0x7fffffff;
    if !magnitude || magnitude >= 0x7f800000 { fail err("usage", "depth_bias outside finite f32 range") }
    bits
}

/** Compile GLSL ES 300 stages and check the linked inputs before drawing.
Use explicit locations, uniform vec4 u_data[N], and sampler2D u_texture0,
u_texture1, ... . Depth compares LESS by default or EQUAL with depth_equal.
Use write_depth: false to test without writing. Disabling depth disables
writes too. Both depth_equal and nonzero depth_bias require depth testing.
Bias offsets depth after clipping by constant device units (positive is
farther). Blending expects straight source alpha over an opaque or
premultiplied destination. Both sides draw by default. Set cull_back to
discard clockwise triangles after projection (X right, Y up). */
def (d: Device) pipeline(vertex: str, fragment: str, layout: [long], depth = true, blend = false,
    write_depth = true, depth_bias = 0.0, depth_equal = false, cull_back = false) -> Result<Pipeline, Error> {
    link_pipeline(d, vertex, fragment, layout, depth, blend, write_depth, depth_bias, depth_equal, cull_back, false)
}

def link_pipeline(d: Device, vertex: str, fragment: str, layout: [long], depth: bool, blend: bool,
    write_depth: bool, depth_bias: float, depth_equal: bool, cull_back: bool, declared: bool) -> Result<Pipeline, Error> {
    let _ = try stride(d, layout);
    if depth_equal && !depth { fail err("usage", "depth_equal requires depth testing") }
    let bias_bits = try bias_units(depth, depth_bias);
    write_depth = depth && write_depth;
    if target.os == "linux" && d.vulkan {
        let linked = try vk.pipeline(drivers[d.vulkan]!, vertex, fragment, layout,
            depth, blend, write_depth, bias_bits, depth_equal, cull_back);
        return {
            device: d, layout: layout[:], program: linked.program, depth, blend, write_depth, bias_bits, depth_equal, cull_back,
            data_location: 0, active_vectors: linked.vectors, vectors: linked.vectors, samplers: linked.samplers, closed: false
        }
    }
    let p: Pipeline = {
        device: d, layout: layout[:], program: 0, depth, blend, write_depth, bias_bits, depth_equal, cull_back,
        data_location: 0, active_vectors: 0, vectors: 0, samplers: 0, closed: false
    };
    try link_gl(p, vertex, fragment, declared);
    p
}

def link_gl(p: Pipeline, vertex: str, fragment: str, declared: bool) -> Result<void, Error> {
    let d = p.device;
    try d.make_current();
    let vs = try compile(d, 0x8b31, "vertex", vertex);
    defer release_shader(d, vs);
    let fs = try compile(d, 0x8b30, "fragment", fragment);
    defer release_shader(d, fs);
    let program = gl(G.CreateProgram);
    if !program { try check(d, "create program"); fail err("shader", "cannot allocate program") }
    gl(G.AttachShader, program, vs);
    gl(G.AttachShader, program, fs);
    gl(G.LinkProgram, program);
    if !property(G.GetProgramiv, program, 0x8b82) {
        let log = log_text(G.GetProgramInfoLog, program);
        gl(G.DeleteProgram, program);
        try check(d, "link program");
        fail err("link", "link: " + log)
    }
    p.program = program;
    if let { error: e } = validate(p, declared) { p.close(); fail e }
}

/** Link a Y stage pair. Keep the declared layout even when the driver
removes unused uniforms, without uploading nonexistent locations.
As in pipeline, depth_bias offsets depth in device units and depth_equal
selects EQUAL instead of LESS. Set cull_back to discard clockwise
triangles after projection (X right, Y up). */
def (d: Device) raster(stages: Program, depth = true, blend = false, write_depth = true,
    depth_bias = 0.0, depth_equal = false, cull_back = false) -> Result<Pipeline, Error> {
    let p = try link_pipeline(d, stages.vertex, stages.fragment, stages.layout,
        depth, blend, write_depth, depth_bias, depth_equal, cull_back, true);
    if stages.vectors < p.active_vectors || stages.vectors > 224 || stages.samplers < p.samplers || stages.samplers > d.max_textures {
        p.close();
        fail err("uniform", "stage reflection does not match the linked program or device limits")
    }
    p.vectors = stages.vectors;
    p.samplers = stages.samplers;
    p
}

let no_uniforms: [f32] = [];
let no_textures: [Texture] = [];

/** Submit indexed triangles, with four f32 values per pipeline uniform vector.
Texture reads observe prior draws on this device without CPU synchronization. */
def (t: Texture) draw(p: Pipeline, m: Mesh, uniforms?: [f32], textures?: [Texture]) -> Result<void, Error> {
    try submit(t, p, m, none, uniforms ?? no_uniforms, textures ?? no_textures);
}

/** Draw one copy of the mesh per record in one indexed GPU call. The pipeline
layout must be the mesh layout followed by the instance layout. An empty
stream validates all inputs but does not submit or change the target. */
def (t: Texture) draw_instanced(p: Pipeline, m: Mesh, instances: Instances, uniforms?: [f32], textures?: [Texture]) -> Result<void, Error> {
    try submit(t, p, m, some(instances), uniforms ?? no_uniforms, textures ?? no_textures);
}

def matches_layout(p: Pipeline, m: Mesh, buf: Instances) -> bool {
    let first = len(m.layout);
    if len(p.layout) != first + len(buf.layout) { return false }
    for i in 0..first { if p.layout[i] != m.layout[i] { return false } }
    for i in 0..len(buf.layout) { if p.layout[first + i] != buf.layout[i] { return false } }
    true
}

def configure_batch(m: Mesh, buf: Instances, vao: long) -> Result<void, Error> {
    let d = m.device;
    gl(G.BindVertexArray, vao);
    // A failed bind must not install attributes on somebody else's VAO.
    try check(d, "bind instanced draw");
    gl(G.BindBuffer, 0x8893, m.ebo);
    gl(G.BindBuffer, ARRAY_BUFFER, m.vbo);
    attributes(m.layout, try stride(d, m.layout), 0);
    gl(G.BindBuffer, ARRAY_BUFFER, buf.vbo);
    attributes(buf.layout, buf.step, len(m.layout));
    try check(d, "configure instanced draw");
}

def bind_batch(m: Mesh, buf: Instances) -> Result<void, Error> {
    let d = m.device;
    let cache = batch_caches[d.context]!;
    if let some(a) = cache.streams[buf.vbo] {
        if a.mesh == m.vao {
            gl(G.BindVertexArray, a.vao);
            try check(d, "bind instanced draw");
            return;
        }
        detach_stream(cache, buf.vbo);
    }
    let vao = gen(G.GenVertexArrays);
    if !vao { try check(d, "create instanced VAO"); fail err("gles", "cannot allocate instanced VAO") }
    if let { error: e } = configure_batch(m, buf, vao) {
        if !d.closed { drop(G.DeleteVertexArrays, vao); }
        fail e
    }
    cache.streams[buf.vbo] = { mesh: m.vao, vao };
    if !(m.vao in cache.meshes) { cache.meshes[m.vao] = set{}; }
    cache.meshes[m.vao]!.add(buf.vbo);
}

def draw_batch(m: Mesh, buf: Instances) -> Result<void, Error> {
    // Keep the private array out of reach of same-context producers.
    defer {
        if !m.device.closed {
            gl(G.BindVertexArray, m.vao);
            gl(G.BindBuffer, ARRAY_BUFFER, m.vbo);
        }
    }
    try bind_batch(m, buf);
    gl(G.DrawElementsInstanced, 4, m.count, 0x1405, 0, buf.count);
}

def submit(t: Texture, p: Pipeline, m: Mesh, batch: Instances?, data: [f32], inputs: [Texture]) -> Result<void, Error> {
    try valid_target(t);
    let d = t.device;
    if p.closed || m.closed || p.device.closed || m.device.closed { fail err("closed", "pipeline or mesh closed") }
    if p.device != d || m.device != d { fail err("device", "pipeline or mesh belongs to another device") }
    if t.float_color && p.blend { fail err("usage", "blending requires an RGBA8 target") }
    if let some(buf) = batch {
        try valid_instances(buf);
        if buf.device != d { fail err("device", "instance buffer belongs to another device") }
        if !matches_layout(p, m, buf) { fail err("layout", "pipeline does not match mesh and instance layouts") }
    } else if p.layout != m.layout { fail err("layout", "pipeline and mesh layouts differ") }
    if len(data) != 4 * p.vectors { fail err("uniform", f"expected {4 * p.vectors} f32 uniform values") }
    if len(inputs) != p.samplers { fail err("uniform", f"expected {p.samplers} textures") }
    for src in inputs { try source(t, src); }
    if let some(buf) = batch { if !buf.count { return; } }
    if target.os == "linux" && d.vulkan {
        let v = drivers[d.vulkan]!;
        let names: [long] = [];
        for input in inputs { names += input.name; }
        try vk.draw(v, t.name, p.program, m.vao, len(m.layout), batch ? batch!.vbo : 0, batch ? batch!.count : 1, data, names);
    } else { try submit_gl(t, p, m, batch, data, inputs); }
    written(t, p.write_depth);
    d.draws++;
}

def submit_gl(t: Texture, p: Pipeline, m: Mesh, batch: Instances?, data: [f32], inputs: [Texture]) -> Result<void, Error> {
    let d = t.device;
    try d.make_current();
    bind_target(t, p.write_depth);
    if p.cull_back {
        // Same-context producers may have changed either mode.
        gl(G.FrontFace, 0x0901); // CCW
        gl(G.CullFace, 0x0405); // BACK
    }
    gl(p.cull_back ? G.Enable : G.Disable, 0x0b44); // CULL_FACE
    gl(p.depth ? G.Enable : G.Disable, 0x0b71);
    if p.depth { gl(G.DepthFunc, p.depth_equal ? 0x0202 : 0x0201); } // EQUAL or LESS
    if p.bias_bits {
        gl(G.PolygonOffset, 0, p.bias_bits); // zero slope factor
        gl(G.Enable, 0x8037); // POLYGON_OFFSET_FILL
    }
    // Restore defaults for same-context producers even if batch binding fails.
    defer {
        if p.bias_bits && !d.closed { gl(G.Disable, 0x8037); }
        if p.depth_equal && !d.closed { gl(G.DepthFunc, 0x0201); }
        if p.cull_back && !d.closed { gl(G.Disable, 0x0b44); }
    }
    gl(p.blend ? G.Enable : G.Disable, 0x0be2);
    if p.blend { gl(G.BlendFuncSeparate, 0x0302, 0x0303, 1, 0x0303); }
    gl(G.UseProgram, p.program);
    if p.active_vectors { gl(G.Uniform4fv, p.data_location, p.active_vectors, ptr_addr(&data[0])); }
    for i in 0..len(inputs) {
        gl(G.ActiveTexture, 0x84c0 + i);
        gl(G.BindTexture, TEXTURE, inputs[i].name);
    }
    if let some(buf) = batch { try draw_batch(m, buf); }
    else {
        gl(G.BindVertexArray, m.vao);
        gl(G.DrawElements, 4, m.count, 0x1405, 0);
    }
    try check(d, "draw indexed triangles");
}
