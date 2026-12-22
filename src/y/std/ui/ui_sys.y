// std/ui/ui_sys.y -- the one window of a ui program, whatever it runs on: Win32, an X
// server, a browser page, or nothing but memory (for tests), and the renderer that
// fills it: the GPU when there is one, the CPU otherwise.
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
import ui_web as web;

export { open, open_headless, close, pump, wait, present, now, alive, vsync, is_headless, on_web, advance_clock,
    set_title, set_cursor, set_dark, copy, paste, resized, width, height, scale, backend, pixels, read_back, type_at, open_url };

let ASKED = env.get("UI_BACKEND") ?? "";

const NOTHING = 0;
const HEADLESS = 1;
const X11 = 2;
const WIN32 = 3;
const WEB = 4;

let kind = NOTHING;
let gpu = false;
let w = 0;
let h = 0;
let s = 64;
let clock = 0;                          // the pretend clock of a headless window, us
let clip: [byte] = [];
clip = mem.zeros(65536);
let clip_n = 0;

def width() -> long { w }
def height() -> long { h }
/** Device pixels per logical pixel, in 1/64. */
def scale() -> long { s }
def is_headless() -> bool { kind == HEADLESS }
def on_web() -> bool { kind == WEB }
/** True when `present` itself waits for the display. */
def vsync() -> bool { gpu && kind != WEB }

/** What draws the window, for people: "x11 + gpu". */
def backend() -> str {
    if kind == X11 { return gpu ? "X11, OpenGL ES" : "X11, software" }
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
    if ASKED == "headless" { return open_headless(ww, hh, 64) }
    if web.open(title, ww, hh) {
        kind = WEB;
        gpu = web.has_gpu();
        font.set_system_glyph(true);
        return true
    }
    if win32.open(title, ww, hh) {
        kind = WIN32;
        gpu = ASKED != "soft" && d3d.open(win32.hwnd(), ASKED == "gpu");
        return true
    }
    if x11.open(title, ww, hh) {
        kind = X11;
        gpu = ASKED != "soft" && gles.open(x11.window_id(), x11.root_visual(), ww, hh, ASKED == "gpu");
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
    kind == X11 ? x11.alive() : kind == WIN32 ? win32.alive() : kind != NOTHING
}

/** Take the size of a RESIZE event. */
def resized(ww: long, hh: long, zoom: long) -> void {
    if ww < 1 || hh < 1 { return; }
    w = min(ww, 8192);
    h = min(hh, 4096);
    s = zoom;
    if !gpu { paint.soft_size(w, h); }
    else if kind == WIN32 { d3d.resize(w, h); }
    else if kind != WEB { gles.resize(w, h); }
}

def pump() -> void {
    if kind == X11 { x11.pump(); }
    else if kind == WIN32 { win32.pump(); }
    else if kind == WEB { web.pump(); }
}

/** Sleep until input arrives, at most `ms`. -1 is until the display's next frame. */
def wait(ms: long) -> void {
    if kind == X11 { x11.wait(ms < 0 ? 8 : ms); }
    else if kind == WIN32 { win32.wait(ms < 0 ? 8 : ms); }
    else if kind == WEB { web.wait(ms); }
}

/** Draw the quad list over `bg` and show it. */
def present(bg: long) -> void {
    if gpu {
        if kind == WEB { web.frame(bg, w, h); }
        else if kind == WIN32 {
            if d3d.frame(bg) { return; }
            // the GPU is gone (a driver update, a remote session): carry on without
            d3d.close();
            gpu = false;
            paint.soft_size(w, h);
            paint.soft_forget();
            present(bg);
        }
        else { gles.frame(bg); }
        return;
    }
    paint.soft_frame(bg, font.atlas_addr(), font.ATLAS, font.atlas_generation());
    font.atlas_clean();
    paint.image_clean();
    for i in 0..paint.damage_count() {
        let x0 = paint.damage_x0(i);
        let y0 = paint.damage_y0(i);
        let x1 = paint.damage_x1(i);
        let y1 = paint.damage_y1(i);
        if kind == X11 { x11.present(paint.soft_pixels(), w, x0, y0, x1, y1); }
        else if kind == WIN32 { win32.present(paint.soft_pixels(), w, x0, y0, x1, y1); }
        else if kind == WEB { web.present(paint.soft_pixels(), w, h, x0, y0, x1, y1); }
    }
}

/** The software renderer's pixels (0xXXRRGGBB), for tests and screenshots. */
def pixels() -> long { paint.soft_pixels() }

/** Copy the GPU's picture as R G B A rows, top first; false without a GPU. */
def read_back(to: long) -> bool {
    if !gpu || kind == WEB || kind == WIN32 { return false }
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
    else if kind == WEB { web.set_title(t); }
}

/** 0 arrow, 1 hand, 2 text, 3 left-right, 4 up-down, 5 move, 6 not allowed. */
def set_cursor(i: long) -> void {
    if kind == X11 { x11.set_cursor(i); }
    else if kind == WIN32 { win32.set_cursor(i); }
    else if kind == WEB { web.set_cursor(i); }
}

def set_dark(on: bool) -> void { if kind == WIN32 { win32.set_dark(on); } else if kind == WEB { web.set_dark(on); } }

/** Text input happens at this device rectangle (an IME or an on-screen keyboard
wants to know); w 0 when no text field has the focus. */
def type_at(x: long, y: long, ww: long, hh: long) -> void { if kind == WEB { web.type_at(x, y, ww, hh); } }

/** Put n bytes of UTF-8 at p on the clipboard. */
def copy(p: long, n: long) -> void {
    if kind == X11 { x11.copy(p, n); }
    else if kind == WIN32 { win32.copy(p, n); }
    else if kind == WEB { web.copy(p, n); }
    else {
        clip_n = min(n, 65536);
        for i in 0..clip_n { clip[i] = mem.load8(p + i) as byte }
    }
}

/** Ask for the clipboard's text: it arrives as a PASTE event. */
def paste() -> void {
    if kind == X11 { x11.paste(); }
    else if kind == WIN32 { win32.paste(); }
    else if kind == WEB { web.paste(); }
    else {
        ev.paste_begin();
        for i in 0..clip_n { ev.paste_byte(clip[i] as long) }
        ev.push(ev.PASTE);
    }
}

def open_url(url: str) -> void { if kind == WEB { web.open_url(url); } }

def close() -> void {
    if gpu && (kind == X11 || kind == HEADLESS) { gles.close(); }
    if gpu && kind == WIN32 { d3d.close(); }
    if kind == X11 { x11.close(); }
    else if kind == WIN32 { win32.close(); }
    else if kind == WEB { web.close(); }
    kind = NOTHING;
}
