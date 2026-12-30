// One window: Win32, AppKit, Wayland, X11, browser or headless.
// UI_PLATFORM selects a window system independently of the renderer.
//
// UI_BACKEND=soft keeps a program off the GPU, UI_BACKEND=gpu accepts even a
// software driver, UI_BACKEND=headless opens no window.
import std.env;
import ui_mem as mem;
import ui_event as ev;
import ui_font as font;
import ui_paint as paint;
import ui_x11 as x11;
import ui_win32 as win32;
import ui_gles as gles;
import ui_d3d as d3d;
import ui_dl as dl;
import ui_wayland as wayland;
import ui_web as host;

export { open, open_headless, close, pump, wait, present, now, alive, vsync, is_headless, on_web, advance_clock,
    set_title, set_cursor, set_dark, copy, paste, resized, width, height, scale, backend, pixels, read_back, type_at, open_url,
    hosted, semantics, reduced_motion, high_contrast };

let ASKED = env.get("UI_BACKEND") ?? "";
let PLATFORM = env.get("UI_PLATFORM") ?? "auto";

const NOTHING = 0;
const HEADLESS = 1;
const X11 = 2;
const WIN32 = 3;
const WEB = 4;
const WAYLAND = 5;
const MACOS = 6;

let kind = NOTHING;
let gpu = false;
let last_bg = 0;
let w = 0;
let h = 0;
let s = 64;
let clock = 0;                          // the pretend clock of a headless window, us
let clip: [byte] = [];
let clip_n = 0;

def width() -> long { w }
def height() -> long { h }
/** Device pixels per logical pixel, in 1/64. */
def scale() -> long { s }
def is_headless() -> bool { kind == HEADLESS }
def on_web() -> bool { kind == WEB }
/** True when `present` itself waits for the display. */
def vsync() -> bool { gpu && kind != WEB }

def hosted() -> bool { kind == WEB || kind == MACOS }
def semantics(nodes: long, count: long, rects: long) -> void { host.semantics(nodes, count, rects); }
def reduced_motion() -> bool {
    if kind == WIN32 { return win32.reduced_motion() }
    if hosted() { return host.reduced_motion() }
    return (env.get("UI_REDUCE_MOTION") ?? "") == "1"
}
def high_contrast() -> bool {
    if kind == WIN32 { return win32.high_contrast() }
    if hosted() { return host.high_contrast() }
    return (env.get("UI_HIGH_CONTRAST") ?? "") == "1"
}

/** What draws the window, for people: "x11 + gpu". */
def backend() -> str {
    if kind == X11 { return gpu ? "X11, OpenGL ES" : "X11, software" }
    if kind == WAYLAND { return gpu ? "Wayland, OpenGL ES" : "Wayland, software" }
    if kind == MACOS { return gpu ? "AppKit, Metal" : "AppKit, Core Graphics" }
    if kind == WIN32 { return gpu ? "Win32, Direct3D 11" : "Win32, software" }
    if kind == WEB { return gpu ? "web, WebGL 2" : "web, software" }
    if kind == HEADLESS { return gpu ? "headless, OpenGL ES" : "headless, software" }
    "none"
}

/** Microseconds since some start. A headless window's clock only moves when told. */
def now() -> long { kind == HEADLESS ? clock : clock_us() }
def advance_clock(us: long) -> void { clock += us; }

/** Open the window, w x h logical pixels. */
def open(title: str, ww: long, hh: long) -> bool {
    font.init();
    if ASKED == "headless" || PLATFORM == "headless" { return open_headless(ww, hh, 64) }
    let auto = PLATFORM == "auto" || PLATFORM == "";
    let prefer = ASKED != "soft";
    let force = ASKED == "gpu";
    if dl.web() || dl.macos() {
        if !auto && PLATFORM != (dl.macos() ? "macos" : "web") { return false }
        if !host.open(title, ww, hh, prefer) { return false }
        kind = dl.macos() ? MACOS : WEB;
        gpu = host.has_gpu();
        font.set_system_glyph(true);
        return true
    }
    if dl.windows() {
        if (!auto && PLATFORM != "win32") || !win32.open(title, ww, hh) { return false }
        kind = WIN32;
        gpu = prefer && d3d.open(win32.hwnd(), force);
        return true
    }
    if PLATFORM == "wayland" || (auto && ((env.get("WAYLAND_DISPLAY") ?? "") != "" || (env.get("WAYLAND_SOCKET") ?? "") != "")) {
        if wayland.open(title, ww, hh, prefer, force) {
            kind = WAYLAND;
            gpu = wayland.has_gpu();
            return true
        }
    }
    if (auto || PLATFORM == "x11") && x11.open(title, ww, hh) {
        kind = X11;
        gpu = prefer && gles.open(x11.window_id(), x11.root_visual(), ww, hh, force);
        return true
    }
    false
}

/** A window that is only memory, at `zoom`/64 device pixels per logical pixel. */
def open_headless(ww: long, hh: long, zoom: long) -> bool {
    font.init();
    kind = HEADLESS;
    ev.push(ev.RESIZE, ww * zoom / 64, hh * zoom / 64, zoom);
    gpu = ASKED == "gpu" && gles.open(0, 0, ww * zoom / 64, hh * zoom / 64, true);
    true
}

def alive() -> bool {
    kind == X11 ? x11.alive() : kind == WIN32 ? win32.alive() : kind == WAYLAND ? wayland.alive() : kind != NOTHING
}

/** Take the size of a RESIZE event. */
def resized(ww: long, hh: long, zoom: long) -> void {
    if ww < 1 || hh < 1 { return; }
    w = min(ww, 8192);
    h = min(hh, 4096);
    s = zoom;
    if !gpu { paint.soft_size(w, h); }
    else if kind == WIN32 { d3d.resize(w, h); }
    else if !hosted() { gles.resize(w, h); }
}

def pump() -> void {
    if kind == X11 { x11.pump(); }
    else if kind == WIN32 { win32.pump(); }
    else if kind == WAYLAND { wayland.pump(); }
    else if hosted() { host.pump(); }
}

/** Sleep until input arrives, at most `ms`. -1 is until the display's next frame. */
def wait(ms: long) -> void {
    if kind == X11 { x11.wait(ms < 0 ? 8 : ms); }
    else if kind == WIN32 { win32.wait(ms < 0 ? 8 : ms); }
    else if kind == WAYLAND { wayland.wait(ms); }
    else if hosted() { host.wait(ms); }
}

/** Draw the quad list over `bg` and show it. */
def present(bg: long) -> void {
    last_bg = bg;
    if gpu {
        if hosted() { if host.frame(bg, w, h) { return; } }
        else if kind == WAYLAND { gles.render(bg); wayland.swap(); return; }
        else if kind == WIN32 {
            if d3d.frame(bg) { return; }
            d3d.close();
        }
        else { gles.frame(bg); return; }
        // Device lost: replay this frame without the GPU.
        gpu = false;
        paint.soft_size(w, h);
        paint.soft_forget();
    }
    paint.soft_frame(bg, font.atlas_addr(), font.ATLAS, font.atlas_generation());
    font.atlas_clean();
    paint.image_clean();
    if kind == WAYLAND {
        if paint.damage_count() > 0 { wayland.present(paint.soft_pixels(), w, h); }
        return;
    }
    for i in 0..paint.damage_count() {
        let x0 = paint.damage_x0(i);
        let y0 = paint.damage_y0(i);
        let x1 = paint.damage_x1(i);
        let y1 = paint.damage_y1(i);
        if kind == X11 { x11.present(paint.soft_pixels(), w, x0, y0, x1, y1); }
        else if kind == WIN32 { win32.present(paint.soft_pixels(), w, x0, y0, x1, y1); }
        else if hosted() { host.present(paint.soft_pixels(), w, h, x0, y0, x1, y1); }
    }
}

/** The software renderer's pixels (0xXXRRGGBB), for tests and screenshots. */
def pixels() -> long { paint.soft_pixels() }

/** Headless GL keeps its back buffer. On a swapped surface replay the
same list on demand rather than reading a discarded buffer. */
def read_back(to: long) -> bool {
    if !gpu { return false }
    if kind != HEADLESS {
        paint.soft_size(w, h);
        paint.soft_frame(last_bg, font.atlas_addr(), font.ATLAS, font.atlas_generation());
        return false
    }
    gles.read_pixels(to);
    // OpenGL's first row is the bottom one
    for y in 0..h / 2 {
        let a: *u32 = ptr_from(to + y * w * 4);
        let b: *u32 = ptr_from(to + (h - 1 - y) * w * 4);
        for x in 0..w { let t = *a; *a = *b; *b = t; a += 1; b += 1; }
    }
    true
}

def set_title(t: str) -> void {
    if kind == X11 { x11.set_title(t); }
    else if kind == WIN32 { win32.set_title(t); }
    else if kind == WAYLAND { wayland.set_title(t); }
    else if hosted() { host.set_title(t); }
}

/** 0 arrow, 1 hand, 2 text, 3 left-right, 4 up-down, 5 move, 6 not allowed. */
def set_cursor(i: long) -> void {
    if kind == X11 { x11.set_cursor(i); }
    else if kind == WIN32 { win32.set_cursor(i); }
    else if kind == WAYLAND { wayland.set_cursor(i); }
    else if hosted() { host.set_cursor(i); }
}

def set_dark(on: bool) -> void { if kind == WIN32 { win32.set_dark(on); } else if hosted() { host.set_dark(on); } }

/** Text input happens at this device rectangle (an IME or an on-screen keyboard
wants to know); w 0 when no text field has the focus. */
def type_at(x: long, y: long, ww: long, hh: long) -> void {
    if hosted() { host.type_at(x, y, ww, hh); }
    else if kind == WAYLAND { wayland.type_at(x, y, ww, hh); }
    else if kind == WIN32 { win32.type_at(x, y, ww, hh); }
}

/** Put n bytes of UTF-8 at p on the clipboard. */
def copy(p: long, n: long) -> void {
    if kind == X11 { x11.copy(p, n); }
    else if kind == WIN32 { win32.copy(p, n); }
    else if kind == WAYLAND { wayland.copy(p, n); }
    else if hosted() { host.copy(p, n); }
    else {
        clip_n = min(n, ev.PASTE_MAX);
        mem.room(clip, clip_n);
        for i in 0..clip_n { clip[i] = mem.load8(p + i) as byte }
    }
}

/** Ask for the clipboard's text: it arrives as a PASTE event. */
def paste() -> void {
    if kind == X11 { x11.paste(); }
    else if kind == WIN32 { win32.paste(); }
    else if kind == WAYLAND { wayland.paste(); }
    else if hosted() { host.paste(); }
    else {
        ev.paste_begin();
        for i in 0..clip_n { ev.paste_byte(clip[i] as long) }
        ev.push(ev.PASTE);
    }
}

def open_url(url: str) -> void {
    if len(url) > 4000 { return; }
    for c in url { if c < 32 || c == 127 { return; } }
    let scheme = url[0:min(len(url), 8)].lower();
    if !((scheme.starts_with("https://") && len(url) > 8) || (scheme.starts_with("http://") && len(url) > 7) || (scheme.starts_with("mailto:") && len(url) > 7)) { return; }
    if hosted() { host.open_url(url); }
    else if kind == WIN32 { win32.open_url(url); }
    else if kind == WAYLAND { wayland.open_url(url); }
    else if kind == X11 {
        let launch = dl.sym("libSDL2-2.0.so.0", "SDL_OpenURL");
        if launch != 0 { dl.call1(launch, dl.cstr(url)); }
    }
}

def close() -> void {
    if gpu && (kind == X11 || kind == HEADLESS) { gles.close(); }
    if gpu && kind == WIN32 { d3d.close(); }
    if kind == X11 { x11.close(); }
    else if kind == WIN32 { win32.close(); }
    else if kind == WAYLAND { wayland.close(); }
    else if hosted() { host.close(); }
    kind = NOTHING;
    gpu = false;
}
