// The browser device: WebGL 2 on the window's canvas, or on a canvas of its
// own when headless. Replaces the GLES entry points; the shared layer still
// validates every resource, size and layout before it gets here.
//
// Programs link precompiled units by function number, so an overlay only adds
// declarations after the base ones: no imports here. Base functions can't name
// a variable declared below them, and reach the driver's state with a call.

def web_check(d: Device, result: long) -> Result<long, Error> {
    if result >= 0 { return result }
    let e = web_problem();
    if e.code == "lost" { d.close(); }
    fail e
}

// ----- Devices -----

def native_window(w: window.Window) -> Result<void, Error> {
    if !w.native_handle() { fail err("unsupported", "expected a browser window") }
}

def open_gles(w: window.Window?, require: str, adapter = -1) -> Result<Device, Error> {
    try web_start();
    let d = device("gles", none); // the same API and shading language; version says WebGL
    let limits: [long; 5] = [0; 5];
    let text: [byte; 2048] = [0; 2048];
    d.context = try web_checked(web_gl("gfx.open", w ? 1 : 0, ptr_addr(&limits[0]), ptr_addr(&text[0]), len(text)));
    d.owner = w;
    d.native = w ? w!.native_handle() : 0;
    d.max_size = limits[0];
    d.max_attributes = limits[1];
    d.max_textures = limits[2];
    d.float_color = limits[3] != 0;
    let names = from_bytes(text[:limits[4]]).split("\n");
    d.driver = names[0];
    d.vendor = names[1];
    d.version = names[2];
    d.driver_version = names[2];
    let label = d.driver.lower();
    d.software = "llvmpipe" in label || "softpipe" in label || "swiftshader" in label || "basic render" in label;
    // The browser synchronizes presentation with the display.
    d.min_interval = 1;
    d.max_interval = 1;
    d.refresh_us = 16667;
    if let some(win) = w { d.surfaces += { win, handle: 1, interval: 1 }; }
    d
}

def open_vulkan(w: window.Window?, adapter: long) -> Result<Device, Error> {
    fail err("unsupported", "Vulkan unavailable in a browser; use gles")
}

def automatic(w: window.Window?, require: str) -> Result<Device, Error> { open_gles(w, require) }

// A page cannot enumerate adapters or compare drivers.
def measured(w: window.Window?, require: str, p: Profile) -> Result<Device, Error> {
    p.report = "calibration unavailable in a browser";
    eligible(try open_gles(w, require), require)
}

def (d: Device) close() -> void {
    if d.closed { return; }
    d.closed = true;
    d.live_targets = 0;
    web_gl("gfx.close", d.context);
    d.surfaces = [];
    d.owner = none;
    d.context = 0;
}

/** Report a closed device or a lost context before starting a frame. */
def (d: Device) make_current() -> Result<void, Error> {
    if d.closed { fail err("closed", "graphics device closed") }
    d.gpu_us = try web_check(d, web_gl("gfx.ready", d.context));
}

def finish_gl(d: Device) -> Result<void, Error> { let _ = try web_check(d, web_gl("gfx.finish", d.context)); }

def compatible(d: Device, w: window.Window) -> Result<void, Error> {
    if d.closed || !w.alive() { fail err("closed", "device or window closed") }
    if !d.native || d.native != w.native_handle() { fail err("unsupported", "presentation requires a browser window and windowed device") }
}

def window_surface(d: Device, w: window.Window, enabled?: bool) -> Result<Surface, Error> {
    for s in d.surfaces { if s.win == w { return s } }
    fail err("unsupported", "device was opened for another window")
}

def discard_surface(d: Device, s: Surface) -> void { s.handle = 0; }

// ----- Color and depth attachments -----

/** Native GL names stay inside the browser's driver. */
def (t: Texture) gles_name() -> Result<long, Error> {
    try valid(t);
    fail err("backend", "native GLES interop is unavailable in a browser")
}

def release_attachments(t: Texture) -> void {
    if t.revision { t.device.live_targets--; }
    web_gl("gfx.release", t.device.context, t.name);
}

def clear_gl(t: Texture, color_value: Color) -> Result<void, Error> {
    let _ = try web_check(t.device, web_gl("gfx.clear", t.device.context, t.name, color_value & 0xffffffff));
}

def target_gl(t: Texture) -> Result<void, Error> {
    let d = t.device;
    t.name = try web_check(d, web_gl("gfx.target", d.context, t.w, t.h, t.sample_depth ? 1 : 0, t.float_color ? 1 : 0));
    t.fbo = t.name;
    t.depth = -t.name;
    if let { error: e } = t.clear() { t.close(); fail e }
}

def filter_gl(t: Texture, enabled: bool) -> Result<void, Error> {
    let _ = try web_check(t.device, web_gl("gfx.linear", t.device.context, t.name, enabled ? 1 : 0));
}

def upload_gl(t: Texture, im: img.Image, x: long, y: long) -> Result<void, Error> {
    let _ = try web_check(t.device, web_gl("gfx.upload", t.device.context, t.name, x, y, im.w, im.h, ptr_addr(&im.px[0])));
}

def capture_gl(t: Texture) -> Result<img.Image, Error> {
    let im = img.create(t.w, t.h);
    let _ = try web_check(t.device, web_gl("gfx.capture", t.device.context, t.name, ptr_addr(&im.px[0])));
    im
}

def blit(src: Texture, dest: long, w: long, h: long, depth = false) -> Result<void, Error> {
    let _ = try web_check(src.device, web_gl("gfx.blit", src.device.context, src.fbo, dest, w, h, depth ? 1 : 0));
}

def present_gl(d: Device, t: Texture, w: window.Window) -> Result<void, Error> { try blit(t, 0, w.width(), w.height()); }

// ----- Indexed geometry -----

def mesh_gl(d: Device, vertices: [f32], elements: [u32], layout: [long], step: long) -> Result<Mesh, Error> {
    let vao = try web_check(d, web_gl("gfx.mesh", d.context, ptr_addr(&vertices[0]), len(vertices),
        ptr_addr(&elements[0]), len(elements), ptr_addr(&layout[0]), len(layout)));
    { device: d, layout: layout[:], count: len(elements), vao, vbo: 0, ebo: 0, closed: false }
}

def release_mesh_gl(m: Mesh) -> void { web_gl("gfx.drop_mesh", m.device.context, m.vao); }

def stream_gl(buf: Instances) -> Result<void, Error> {
    buf.vbo = try web_check(buf.device, web_gl("gfx.stream", buf.device.context, ptr_addr(&buf.layout[0]), len(buf.layout)));
}

def release_stream_gl(buf: Instances) -> void {
    if buf.vbo { web_gl("gfx.drop_stream", buf.device.context, buf.vbo); }
}

def update_gl(buf: Instances, data: [f32], count: long) -> Result<void, Error> {
    let _ = try web_check(buf.device, web_gl("gfx.update", buf.device.context, buf.vbo, ptr_addr(&data[0]), len(data)));
}

// ----- Programs and draws -----

def link_gl(p: Pipeline, vertex: str, fragment: str, declared: bool) -> Result<void, Error> {
    let d = p.device;
    if !len(vertex) || !len(fragment) { fail err("shader", "empty shader") }
    let flags = (p.depth ? 1 : 0) | (p.blend ? 2 : 0) | (p.write_depth ? 4 : 0) | (p.depth_equal ? 8 : 0)
        | (p.cull_back ? 16 : 0) | (declared ? 32 : 0);
    let out: [long; 2] = [0; 2];
    p.program = try web_check(d, web_gl("gfx.link", d.context, web_text(vertex), len(vertex), web_text(fragment), len(fragment),
        ptr_addr(&p.layout[0]), len(p.layout), flags, p.bias_bits, d.max_textures, ptr_addr(&out[0])));
    p.vectors = out[0];
    p.active_vectors = out[0];
    p.samplers = out[1];
}

def release_program_gl(p: Pipeline) -> void { web_gl("gfx.drop_program", p.device.context, p.program); }

def submit_gl(t: Texture, p: Pipeline, m: Mesh, batch: Instances?, data: [f32], inputs: [Texture]) -> Result<void, Error> {
    let d = t.device;
    if d.closed { fail err("closed", "graphics device closed") }
    let s = web_driver();
    for i in 0..len(inputs) { s.names[i] = inputs[i].name; }
    s.block[0] = d.context;
    s.block[1] = t.name;
    s.block[2] = p.program;
    s.block[3] = m.vao;
    s.block[4] = batch ? batch!.vbo : 0;
    s.block[5] = batch ? batch!.count : 1;
    s.block[6] = len(data) ? ptr_addr(&data[0]) : 0;
    s.block[7] = ptr_addr(&s.names[0]);
    s.block[8] = len(inputs);
    let _ = try web_check(d, web_gl("gfx.draw", ptr_addr(&s.block[0])));
}

// ----- The driver -----

embed WEB_SCRIPT from "webgl.js";

// One packed draw and its textures, and the host functions by name.
type WebDriver = { block: [long], names: [long], handles: { str => long } };
let web_shared: WebDriver = { block: [], names: [], handles: {} };
def web_driver() -> WebDriver { web_shared }

// The address of a string's bytes, after its length word.
def web_text(s: str) -> long { let t = s; let p: *long = ptr_from(ptr_addr(&t)); *p + 8 }

def web_sym(name: str) -> long {
    let p: *byte = ptr_from(web_text(name));
    os_call("y_os_host_sym", p, len(name))
}

// Loads the script on first use, so a program without a device never does.
def web_start() -> Result<void, Error> {
    if len(web_shared.block) { return; }
    let eval = web_sym("web.eval");
    let out: [byte; 16] = [0; 16];
    let args: [long; 4] = [web_text(WEB_SCRIPT), len(WEB_SCRIPT), ptr_addr(&out[0]), len(out)];
    if eval <= 0 || os_call("y_os_host_call", eval, &args[0], 4) != 2 || out[0] != 'o' {
        fail { code: "unsupported", message: "WebGL 2 needs a browser page" }
    }
    for i in 0..9 { web_shared.block += 0; }
    for i in 0..32 { web_shared.names += 0; }
}

def web_gl(name: str, a = 0, b = 0, c = 0, d = 0, e = 0, f = 0, g = 0, h = 0, i = 0, j = 0, k = 0) -> long {
    let handle = web_shared.handles[name] ?? 0;
    if handle == 0 {
        handle = web_sym(name);
        web_shared.handles[name] = handle;
    }
    let args: [long; 11] = [a, b, c, d, e, f, g, h, i, j, k];
    os_call("y_os_host_call", handle, &args[0], 11)
}

// The driver's description of the last negative result.
def web_problem() -> Error {
    let out: [byte; 4096] = [0; 4096];
    let n = web_gl("gfx.error", ptr_addr(&out[0]), len(out));
    let lines = from_bytes(out[:max(0, n)]).split("\n");
    if len(lines) < 2 { return { code: "webgl", message: "WebGL call failed" } }
    { code: lines[0], message: join(lines[1:], "\n") }
}

def web_checked(result: long) -> Result<long, Error> {
    if result < 0 { fail web_problem() }
    result
}
