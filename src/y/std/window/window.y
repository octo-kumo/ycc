// Standalone windows. One event thread owns the native windows and scheduler.
// No renderer or widget state is needed, even for native input.
import std.syslib as dl;
import std.struct;
import std.utf8;

export {
    Window, Error, Event, open, headless, close, alive, is_headless, x_display, native_handle, visual_id,
    retain_display, release_display, width, height, logical_width, logical_height, scale, dpi,
    resize, set_scale, set_title, set_cursor, set_visible, set_fullscreen, key_down, send,
    request_close, cancel_close, invalidate, invalidate_after, poll, wait, frame, run,
    KEY, TEXT, MOVE, BUTTON, WHEEL, RESIZE, FOCUS, CLOSE, EXPOSE, SUSPEND, FULLSCREEN,
    LEFT, RIGHT, MIDDLE, SHIFT, CTRL, ALT, SUPER, ARROW, HAND, IBEAM, CROSSHAIR
};

type Error = { message: str };

/** Raw events, in delivery order. Positions and sizes are drawable pixels.
KEY: virtual key, down, modifiers, repeat. TEXT: Unicode scalar, modifiers.
MOVE: x, y. BUTTON: x, y, button, down. WHEEL: x, y, dx, dy in 1/64 logical pixels.
RESIZE: width, height, scale. FOCUS/SUSPEND/FULLSCREEN: active (1 or 0). */
type Event = { kind: long, a: long, b: long, c: long, d: long };
const KEY = 1;
const TEXT = 2;
const MOVE = 3;
const BUTTON = 4;
const WHEEL = 5;
const RESIZE = 6;
const FOCUS = 7;
const CLOSE = 8;
const EXPOSE = 9;
const SUSPEND = 10;
const FULLSCREEN = 11;
const LEFT = 1;
const RIGHT = 2;
const MIDDLE = 4;
const SHIFT = 1;
const CTRL = 2;
const ALT = 4;
const SUPER = 8;
const ARROW = 0;
const HAND = 1;
const IBEAM = 2;
const CROSSHAIR = 3;

type Bounds = { x: long, y: long, width: long, height: long, redirected: bool };

/** A window with stable id. Treat fields as read-only. `events` belongs to
one frame; `redraw` means this window is ready to draw in that frame. */
type Window = {
    id: long, title: str, closed: bool, close_requested: bool, focused: bool, suspended: bool,
    fullscreen: bool, cursor: long, mouse_x: long, mouse_y: long, buttons: long, mods: long,
    events: [Event], redraw: bool,
    px: long, py: long, zoom: long, requested_w: long, requested_h: long,
    keys: [long], pending: [Event], next_event: long,
    dirty: bool, deadline: long, simulated: bool, handle: long, ic: long, holds: long, wm_changed: bool,
    restore: Bounds?, win: WinState?
};

let windows: [Window] = [];
let serial = 0;
let managed = false;
let display = 0;
let root = 0;
let visual = 0;
let references = 0;
let input_method = 0;

// The spliced backend shares the event constants and window registry above.
import win32 from "./win32.y";

def (w: Window) alive() -> bool { !w.closed }
def (w: Window) is_headless() -> bool { w.simulated }
/** Xlib Display* borrowed until close. Native access is for presentation backends. */
def (w: Window) x_display() -> long { w.handle == 0 ? 0 : display }
/** Borrowed HWND on Windows, XID on X11, zero for headless or closed windows. */
def (w: Window) native_handle() -> long { w.handle }
def (w: Window) visual_id() -> long { w.handle == 0 ? 0 : visual }
/** Width of the drawable in physical pixels. */
def (w: Window) width() -> long { w.px }
/** Height of the drawable in physical pixels. */
def (w: Window) height() -> long { w.py }
/** Pixels per logical pixel, in sixty-fourths. */
def (w: Window) scale() -> long { w.zoom }
def (w: Window) dpi() -> long { (w.zoom * 96 + 32) / 64 }
def (w: Window) logical_width() -> long { logical(w.px, w.zoom, w.requested_w) }
def (w: Window) logical_height() -> long { logical(w.py, w.zoom, w.requested_h) }

def valid_scale(s: long) -> bool { s >= 32 && s <= 512 }
def pixels(n: long, s: long) -> long { (n * s + 32) / 64 }
// At scales below 100% several logical sizes can round to the same pixel.
def logical(n: long, s: long, requested: long) -> long {
    pixels(requested, s) == n ? requested : max(1, (n * 64 + s / 2) / s)
}
def valid_size(width: long, height: long, scale: long) -> bool {
    if !valid_scale(scale) || width < 1 || height < 1 || width > 65534 || height > 65534 { return false }
    pixels(width, scale) <= 32767 && pixels(height, scale) <= 32767
}

def create(title: str, width: long, height: long, scale: long, handle: long) -> Window {
    serial++;
    let w: Window = {
        id: serial, title, closed: false, close_requested: false, focused: false, suspended: false,
        fullscreen: false, cursor: ARROW, mouse_x: -1, mouse_y: -1, buttons: 0, mods: 0,
        events: [], redraw: false, px: pixels(width, scale), py: pixels(height, scale), zoom: scale,
        requested_w: width, requested_h: height, keys: [0, 0, 0, 0],
        pending: [], next_event: 0, dirty: true, deadline: 0,
        simulated: handle == 0, handle, ic: 0, holds: 0, wm_changed: false, restore: none, win: none
    };
    windows += w;
    w
}

/** Create an independent simulated window. Dimensions are logical, scale 64 is 100%.
No display, driver or rendering resources are opened. Close explicitly, e.g. `defer w.close()`. */
def headless(width: long, height: long, scale = 64) -> Result<Window, Error> {
    if !valid_size(width, height, scale) { fail { message: "invalid window size or scale" } }
    create("", width, height, scale, 0)
}

def (w: Window) key_down(key: long) -> bool {
    key > 0 && key < 256 && (w.keys[key / 64] & (1 << (key % 64))) != 0
}

def clear_input(w: Window) -> void {
    w.buttons = 0;
    w.mods = 0;
    for i in 0..4 { w.keys[i] = 0 }
}

// Update input and lifecycle exactly once, before delivery in either API.
def emit(w: Window, kind: long, a = 0, b = 0, c = 0, d = 0) -> void {
    if kind == KEY {
        w.mods = c;
        if a > 0 && a < 256 {
            let bit = 1 << (a % 64);
            if b != 0 { w.keys[a / 64] |= bit } else { w.keys[a / 64] &= ~bit }
        }
    } else if kind == MOVE || kind == BUTTON || kind == WHEEL {
        w.mouse_x = a;
        w.mouse_y = b;
        if kind == BUTTON {
            if d != 0 { w.buttons |= c } else { w.buttons &= ~c }
        }
    } else if kind == RESIZE {
        w.px = a;
        w.py = b;
        w.zoom = c;
    } else if kind == FOCUS {
        w.focused = a != 0;
        if !w.focused { clear_input(w) }
    } else if kind == SUSPEND {
        w.suspended = a != 0;
    } else if kind == FULLSCREEN {
        w.fullscreen = a != 0;
    } else if kind == CLOSE {
        if w.close_requested { return; }
        w.close_requested = true;
    }
    w.dirty = true;
    let n = len(w.pending);
    if n > 0 && (kind == MOVE || kind == EXPOSE || kind == RESIZE) && w.pending[n - 1].kind == kind {
        w.pending[n - 1] = { kind, a, b, c, d };
    } else {
        w.pending += { kind, a, b, c, d };
    }
}

/** Feed a raw event to a simulated window. Invalid kinds, sizes and closed or
native windows are rejected. Consecutive motion, resize or expose events coalesce. */
def (w: Window) send(kind: long, a = 0, b = 0, c = 0, d = 0) -> bool {
    if w.closed || !w.simulated || kind < KEY || kind > FULLSCREEN { return false }
    if kind == RESIZE && (a < 1 || b < 1 || a > 32767 || b > 32767 || !valid_scale(c)) { return false }
    if kind == TEXT && utf8.len_of(a) == 0 { return false }
    emit(w, kind, a, b, c, d);
    true
}

/** Request close without destroying anything. The manual loop decides when to close. */
def (w: Window) request_close() -> void { if !w.closed { emit(w, CLOSE) } }
def (w: Window) cancel_close() -> void { w.close_requested = false; }

// Xlib on Linux LP64. Resolve once, without linking a display dependency into
// a headless application or delegating native state to another subsystem.
const X11 = "libX11.so.6";
let symbols: { str => long } = {};
let wm_protocols = 0;
let wm_delete = 0;
let wm_state = 0;
let wm_full = 0;
let wm_name = 0;
let utf_string = 0;

def x(name: str) -> long { symbols[name]! }
def load_xlib() -> bool {
    if target.os != "linux" || target.arch != "x64" || !dl.ready() { return false }
    if len(symbols) != 0 { return true }
    let resolved: { str => long } = {};
    let names = [
        "XOpenDisplay", "XCloseDisplay", "XDefaultRootWindow", "XDefaultScreen", "XDefaultVisual",
        "XVisualIDFromVisual", "XGetDefault", "XConnectionNumber", "XInternAtom", "XCreateSimpleWindow",
        "XSelectInput", "XSetWMProtocols", "XStoreName", "XChangeProperty", "XMapWindow", "XUnmapWindow",
        "XGetWindowAttributes", "XMoveResizeWindow", "XRaiseWindow", "XResizeWindow", "XDestroyWindow",
        "XFlush", "XSync", "XPending", "XNextEvent", "XSendEvent",
        "XGetWindowProperty", "XFree", "XCreateFontCursor", "XDefineCursor", "XFreeCursor",
        "XLookupKeysym", "XLookupString", "XRefreshKeyboardMapping", "XOpenIM", "XCloseIM",
        "XCreateIC", "XDestroyIC", "XSetICFocus", "XUnsetICFocus", "XFilterEvent", "Xutf8LookupString"
    ];
    for name in names {
        let fn = dl.sym(X11, name);
        if fn == 0 { return false }
        resolved[name] = fn;
    }
    symbols = resolved;
    true
}

def atom(name: str) -> long { dl.call3(x("XInternAtom"), display, dl.cstr(name), 0) }
def flush() -> void { dl.call1(x("XFlush"), display); }

def connect() -> bool {
    if display != 0 { return true }
    if !load_xlib() { return false }
    display = dl.call1(x("XOpenDisplay"), 0);
    if display == 0 { return false }
    root = dl.call1(x("XDefaultRootWindow"), display);
    let screen = dl.call1(x("XDefaultScreen"), display);
    visual = dl.call1(x("XVisualIDFromVisual"), dl.call2(x("XDefaultVisual"), display, screen));
    wm_protocols = atom("WM_PROTOCOLS");
    wm_delete = atom("WM_DELETE_WINDOW");
    wm_state = atom("_NET_WM_STATE");
    wm_full = atom("_NET_WM_STATE_FULLSCREEN");
    wm_name = atom("_NET_WM_NAME");
    utf_string = atom("UTF8_STRING");
    input_method = dl.call4(x("XOpenIM"), display, 0, 0, 0);
    let repeat = dl.sym(X11, "XkbSetDetectableAutoRepeat");
    if repeat != 0 { dl.call3(repeat, display, 1, 0); }
    true
}

def disconnect_unused() -> void {
    if references != 0 || display == 0 { return; }
    if input_method != 0 { dl.call1(x("XCloseIM"), input_method); input_method = 0; }
    dl.call1(x("XCloseDisplay"), display);
    display = 0;
}

/** Keep the display (not the window) alive for a presentation device. Pair
with `release_display` on the same window, even if that window has closed. */
def (w: Window) retain_display() -> void {
    if target.os != "windows" && w.handle != 0 { w.holds++; references++; }
}
def (w: Window) release_display() -> void {
    if w.holds == 0 { return; }
    w.holds--;
    references--;
    if target.os != "windows" { disconnect_unused(); }
}

def default_scale() -> long {
    let p = dl.call3(x("XGetDefault"), display, dl.cstr("Xft"), dl.cstr("dpi"));
    if p == 0 { return 64 }
    let n = 0;
    for i in 0..4 {
        let v: *byte = ptr_from(p + i);
        let digit = *v as long - 48;
        if digit < 0 || digit > 9 { break }
        n = n * 10 + digit;
    }
    n >= 48 && n <= 768 ? (n * 64 + 48) / 96 : 64
}

def valid_title(title: str) -> bool {
    len(title) <= 65535 && !title.contains("\0") && utf8.invalid_at(title) == none
}

def name_window(w: Window) -> void {
    let text = struct.cstr(w.title);
    let p = ptr_addr(&text[0]);
    dl.call3(x("XStoreName"), display, w.handle, p);
    let args: [long; 8] = [display, w.handle, wm_name, utf_string, 8, 0, p, len(w.title)];
    dl.call(x("XChangeProperty"), &args[0], 8);
    flush();
}

/** Open a native window. Pass logical dimensions; scale 0 uses desktop DPI.
Visible windows never silently fall back to headless. Close presentation resources
before closing their native window. */
def open(title: str, width: long, height: long, scale = 0) -> Result<Window, Error> {
    if !valid_title(title) { fail { message: "invalid window title" } }
    if width < 1 || height < 1 || (scale != 0 && !valid_size(width, height, scale)) {
        fail { message: "invalid window size or scale" }
    }
    if target.os == "windows" { win_open(title, width, height, scale) }
    else { x_open(title, width, height, scale) }
}

def x_open(title: str, width: long, height: long, scale: long) -> Result<Window, Error> {
    if !connect() { fail { message: "X11 display unavailable (requires Linux x64 and libX11)" } }
    let zoom = scale == 0 ? default_scale() : scale;
    if !valid_size(width, height, zoom) {
        disconnect_unused();
        fail { message: "invalid window size or scale" }
    }
    let args: [long; 9] = [display, root, 0, 0, pixels(width, zoom), pixels(height, zoom), 0, 0, 0];
    let handle = dl.call(x("XCreateSimpleWindow"), &args[0], 9);
    if handle == 0 {
        disconnect_unused();
        fail { message: "cannot create X11 window" }
    }
    references++;
    let w = create(title, width, height, zoom, handle);
    // Key, button, crossing, motion, expose, visibility, structure, focus, property.
    let mask = 0x7f | (1 << 15) | (1 << 16) | (1 << 17) | (1 << 21) | (1 << 22);
    dl.call3(x("XSelectInput"), display, handle, mask);
    dl.call4(x("XSetWMProtocols"), display, handle, ptr_addr(&wm_delete), 1);
    name_window(w);
    if input_method != 0 {
        // XIMPreeditNothing | XIMStatusNothing. Xlib returns committed UTF-8.
        let ic: [long; 8] = [input_method, dl.cstr("inputStyle"), 0x408, dl.cstr("clientWindow"), handle, dl.cstr("focusWindow"), handle, 0];
        w.ic = dl.call(x("XCreateIC"), &ic[0], 8);
    }
    dl.call2(x("XMapWindow"), display, handle);
    dl.call2(x("XSync"), display, 0);
    w
}

def destroy(w: Window, native_gone: bool) -> void {
    if w.closed { return; }
    w.closed = true;
    w.focused = false;
    w.redraw = false;
    clear_input(w);
    w.pending = [];
    w.events = [];
    for i in 0..len(windows) {
        if windows[i] == w { windows.remove(i); break }
    }
    if w.handle == 0 { return; }
    if target.os == "windows" {
        win_destroy(w, native_gone);
    } else {
        x_destroy(w, native_gone);
    }
    w.handle = 0;
}

def x_destroy(w: Window, native_gone: bool) -> void {
    if w.ic != 0 { dl.call1(x("XDestroyIC"), w.ic); w.ic = 0; }
    if !native_gone { dl.call2(x("XDestroyWindow"), display, w.handle); flush(); }
    references--;
    disconnect_unused();
}

/** Destroy only this window. Repeated closes are harmless. */
def (w: Window) close() -> void { destroy(w, false) }

def (w: Window) set_title(title: str) -> Result<void, Error> {
    if w.closed { fail { message: "window is closed" } }
    if !valid_title(title) { fail { message: "invalid window title" } }
    if target.os == "windows" {
        if !w.simulated && !win_title(w, title) { fail { message: "cannot change Win32 window title" } }
        w.title = title;
    } else {
        w.title = title;
        if !w.simulated { name_window(w); }
    }
}

/** Request a logical size. X11 changes take effect on ConfigureNotify; a
window manager can choose a different size. Win32 and headless changes are
immediate; resizing in borderless fullscreen updates the restore size. */
def (w: Window) resize(width: long, height: long) -> Result<void, Error> {
    if w.closed { fail { message: "window is closed" } }
    if !valid_size(width, height, w.zoom) { fail { message: "invalid window size" } }
    let a = pixels(width, w.zoom);
    let b = pixels(height, w.zoom);
    let same_pixels = a == w.px && b == w.py;
    let changed = width != w.logical_width() || height != w.logical_height();
    w.requested_w = width;
    w.requested_h = height;
    // In borderless fullscreen a resize targets the restored window.
    if let some(previous) = w.restore { previous.width = a; previous.height = b; return; }
    if w.simulated || (same_pixels && changed) { emit(w, RESIZE, a, b, w.zoom) }
    if w.simulated { return; }
    if target.os == "windows" {
        if !win_resize(w, a, b) { fail { message: "cannot resize Win32 window" } }
    } else { x_resize(w, a, b); }
}

def x_resize(w: Window, width: long, height: long) -> void {
    dl.call4(x("XResizeWindow"), display, w.handle, width, height);
    flush();
}

/** Change logical density, leaving the drawable unchanged. */
def (w: Window) set_scale(scale: long) -> Result<void, Error> {
    if w.closed { fail { message: "window is closed" } }
    if !valid_scale(scale) { fail { message: "invalid scale (expected 32..512)" } }
    if let some(state) = w.win { state.auto_scale = false; }
    if scale != w.zoom { emit(w, RESIZE, w.px, w.py, scale) }
}

def (w: Window) set_cursor(cursor: long) -> Result<void, Error> {
    if w.closed { fail { message: "window is closed" } }
    if cursor < ARROW || cursor > CROSSHAIR { fail { message: "unknown cursor" } }
    if target.os == "windows" {
        if !w.simulated { win_cursor(w, cursor); }
    } else if !w.simulated {
        if !x_cursor(w, cursor) { fail { message: "cannot create X11 cursor" } }
    }
    w.cursor = cursor;
}

def x_cursor(w: Window, cursor: long) -> bool {
    let glyph = cursor == HAND ? 60 : cursor == IBEAM ? 152 : cursor == CROSSHAIR ? 34 : 68;
    let id = dl.call2(x("XCreateFontCursor"), display, glyph);
    if id == 0 { return false }
    dl.call3(x("XDefineCursor"), display, w.handle, id);
    dl.call2(x("XFreeCursor"), display, id);
    flush();
    true
}

def (w: Window) set_visible(visible: bool) -> void {
    if w.closed { return; }
    if w.simulated {
        if !visible && w.focused { emit(w, FOCUS, 0) }
        if visible == w.suspended { emit(w, SUSPEND, visible ? 0 : 1) }
    } else if target.os == "windows" {
        win_visible(w, visible);
    } else { x_visible(w, visible); }
}

def x_visible(w: Window, visible: bool) -> void {
    dl.call2(x(visible ? "XMapWindow" : "XUnmapWindow"), display, w.handle);
    flush();
}

// XWindowAttributes on LP64: the first two words are pairs of ints, and
// all_event_masks is at byte 96. A WM owns SubstructureRedirect on the root.
def bounds(handle: long) -> Bounds? {
    let data: [long; 17] = [0; 17];
    if !(dl.call3(x("XGetWindowAttributes"), display, handle, ptr_addr(&data[0])) & 0xffffffff) { return none }
    some({ x: low_int(data[0]), y: data[0] >> 32, width: low_int(data[1]), height: data[1] >> 32,
        redirected: (data[12] & (1 << 20)) != 0 })
}

// A bare server has nobody to answer EWMH requests. Move the very same
// drawable so renderers keep their surfaces. Save real geometry, including
// native moves and resizes that may not have reached the event pump yet.
def bare_fullscreen(w: Window, desktop: Bounds, enabled: bool) -> void {
    if enabled == (w.restore != none) { return; }
    let target_bounds = desktop;
    if enabled {
        let some(previous) = bounds(w.handle) else { return; }
        w.restore = some(previous);
    } else {
        target_bounds = w.restore!;
        w.restore = none;
    }
    let args: [long; 6] = [display, w.handle, target_bounds.x, target_bounds.y, target_bounds.width, target_bounds.height];
    dl.call(x("XMoveResizeWindow"), &args[0], 6);
    if enabled { dl.call2(x("XRaiseWindow"), display, w.handle); }
    // Queue ConfigureNotify before reporting the change. An already
    // screen-sized window may not receive a configure event at all.
    dl.call2(x("XSync"), display, 0);
    w.wm_changed = true;
}

/** Request fullscreen or windowed mode on the same drawable. Watch
FULLSCREEN or `fullscreen` after pumping events for the actual state.
On Win32 this covers the current monitor, on bare X11 the root window.
Leaving either mode restores the previous window bounds. */
def (w: Window) set_fullscreen(enabled: bool) -> void {
    if w.closed { return; }
    if w.simulated {
        if w.fullscreen != enabled { emit(w, FULLSCREEN, enabled ? 1 : 0) }
        return;
    }
    if target.os == "windows" { win_fullscreen(w, enabled); }
    else { x_fullscreen(w, enabled); }
}

def x_fullscreen(w: Window, enabled: bool) -> void {
    let some(desktop) = bounds(root) else { return; }
    if !desktop.redirected || w.restore {
        bare_fullscreen(w, desktop, enabled);
        return;
    }
    let msg: [long; 24] = [0; 24];
    msg[0] = 33;
    msg[3] = display;
    msg[4] = w.handle;
    msg[5] = wm_state;
    msg[6] = 32;
    msg[7] = enabled ? 1 : 0;
    msg[8] = wm_full;
    msg[10] = 1;
    let args: [long; 6] = [display, root, 0, (1 << 19) | (1 << 20), ptr_addr(&msg[0]), 0];
    dl.call(x("XSendEvent"), &args[0], 5);
    flush();
}

def update_fullscreen(w: Window) -> void {
    if w.restore {
        let some(desktop) = bounds(root) else { return; }
        let some(actual) = bounds(w.handle) else { return; }
        let full = actual.x == desktop.x && actual.y == desktop.y && actual.width == desktop.width && actual.height == desktop.height;
        if !full { w.restore = none; }
        if full != w.fullscreen { emit(w, FULLSCREEN, full ? 1 : 0) }
        return;
    }
    // XGetWindowProperty returns 32-bit atoms in native longs, owned by Xlib.
    let out: [long; 5] = [0; 5];
    let args: [long; 12] = [display, w.handle, wm_state, 0, 1024, 0, 4,
        ptr_addr(&out[0]), ptr_addr(&out[1]), ptr_addr(&out[2]), ptr_addr(&out[3]), ptr_addr(&out[4])];
    let status = dl.call(x("XGetWindowProperty"), &args[0], 12);
    if status != 0 { return; }
    let full = false;
    if out[4] != 0 {
        if out[0] == 4 && out[1] == 32 {
            for i in 0..out[2] {
                let at: *long = ptr_from(out[4] + i * 8);
                if *at == wm_full { full = true; break }
            }
        }
        dl.call1(x("XFree"), out[4]);
    }
    if full != w.fullscreen { emit(w, FULLSCREEN, full ? 1 : 0) }
}

// Virtual key numbers match the raw events in the existing UI backends.
// Text commits come separately from Xlib, not from the virtual key.
def virtual_key(sym: long) -> long {
    if sym >= 97 && sym <= 122 { return sym - 32 }
    if sym >= 48 && sym <= 57 || sym >= 65 && sym <= 90 || sym == 32 { return sym }
    if sym >= 0xffbe && sym <= 0xffd5 { return 112 + sym - 0xffbe }
    if sym >= 0xffb0 && sym <= 0xffb9 { return 96 + sym - 0xffb0 }
    match sym {
        59 => 186, 61 => 187, 44 => 188, 45 => 189, 46 => 190, 47 => 191, 96 => 192,
        91 => 219, 92 => 220, 93 => 221, 39 => 222,
        0xff08 => 8, 0xff09 | 0xfe20 => 9, 0xff0d | 0xff8d => 13, 0xff1b => 27,
        0xff50 | 0xff95 => 36, 0xff51 | 0xff96 => 37, 0xff52 | 0xff97 => 38,
        0xff53 | 0xff98 => 39, 0xff54 | 0xff99 => 40, 0xff55 | 0xff9a => 33,
        0xff56 | 0xff9b => 34, 0xff57 | 0xff9c => 35, 0xff63 | 0xff9e => 45,
        0xffff | 0xff9f => 46, 0xffe1 | 0xffe2 => 16, 0xffe3 | 0xffe4 => 17,
        0xffe9 | 0xffea => 18, 0xffeb => 91, 0xffec => 92,
        _ => 0
    }
}

def text_input(w: Window, event: long, mods: long) -> void {
    let buffer: [byte] = [0; 128];
    if w.ic != 0 {
        let status = 0;
        let args: [long; 6] = [w.ic, event, ptr_addr(&buffer[0]), len(buffer), 0, ptr_addr(&status)];
        let n = dl.call(x("Xutf8LookupString"), &args[0], 6) & 0xffffffff;
        // XBufferOverflow leaves the event unconsumed; retry a long commit.
        if low_int(status) == -1 && n > len(buffer) && n <= 1048576 {
            buffer = struct.zeros(n);
            args[2] = ptr_addr(&buffer[0]);
            args[3] = n;
            n = dl.call(x("Xutf8LookupString"), &args[0], 6) & 0xffffffff;
        }
        if n > 0 && n <= len(buffer) && (status == 2 || status == 4) {
            for cp in utf8.codes(from_bytes(buffer[:n])) {
                if cp >= 32 && cp != 127 { emit(w, TEXT, cp, mods) }
            }
        }
    } else {
        // XLookupString commits Latin-1 if no input method can be opened.
        let args: [long; 6] = [event, ptr_addr(&buffer[0]), len(buffer), 0, 0, 0];
        let n = dl.call(x("XLookupString"), &args[0], 5) & 0xffffffff;
        for i in 0..min(n, len(buffer)) {
            let cp = buffer[i] as long;
            if cp >= 32 && cp != 127 { emit(w, TEXT, cp, mods) }
        }
    }
}

def key_event(w: Window, event: long, state: long, down: bool) -> void {
    let key = virtual_key(dl.call2(x("XLookupKeysym"), event, 0));
    let mods = (state & 1) | ((state & 12) >> 1) | ((state & 64) >> 3);
    let bit = key == 16 ? SHIFT : key == 17 ? CTRL : key == 18 ? ALT : key == 91 || key == 92 ? SUPER : 0;
    mods = down ? mods | bit : mods & ~bit;
    emit(w, KEY, key, down ? 1 : 0, mods, down && w.key_down(key) ? 1 : 0);
    if down && (mods & (CTRL | SUPER)) == 0 && ((mods & ALT) == 0 || (state & 128) != 0) {
        text_input(w, event, mods);
    }
}

def button_event(w: Window, px: long, py: long, button: long, state: long, down: bool) -> void {
    if button >= 1 && button <= 3 {
        emit(w, BUTTON, px, py, button == 1 ? LEFT : button == 2 ? MIDDLE : RIGHT, down ? 1 : 0);
    } else if down && button >= 4 && button <= 7 {
        let step = (button & 1) == 0 ? -56 * 64 : 56 * 64;
        let horizontal = button >= 6 || (state & 1) != 0;
        emit(w, WHEEL, px, py, horizontal ? step : 0, horizontal ? 0 : step);
    }
}

// XEvent is a union padded to 24 native longs. LP64 XAnyEvent.window is
// word 4; XKeyEvent.x/y and state/detail are pairs of C ints in words 8/10.
let event_buf: [long; 24] = [0; 24];
def low_int(pair: long) -> long { pair as i32 as long }

def dispatch(w: Window, kind: long) -> void {
    if kind == 2 || kind == 3 {
        key_event(w, ptr_addr(&event_buf[0]), low_int(event_buf[10]), kind == 2);
    } else if kind == 4 || kind == 5 {
        button_event(w, low_int(event_buf[8]), event_buf[8] >> 32, event_buf[10] >> 32, low_int(event_buf[10]), kind == 4);
    } else if kind == 6 || kind == 7 {
        emit(w, MOVE, low_int(event_buf[8]), event_buf[8] >> 32);
    } else if kind == 8 {
        if w.buttons == 0 { emit(w, MOVE, -1, -1) }
    } else if kind == 9 || kind == 10 {
        if w.ic != 0 { dl.call1(x(kind == 9 ? "XSetICFocus" : "XUnsetICFocus"), w.ic); }
        emit(w, FOCUS, kind == 9 ? 1 : 0);
    } else if kind == 12 {
        emit(w, EXPOSE);
    } else if kind == 15 || kind == 18 || kind == 19 {
        let hidden = kind == 18 || (kind == 15 && low_int(event_buf[5]) == 2);
        if hidden != w.suspended { emit(w, SUSPEND, hidden ? 1 : 0) }
    } else if kind == 17 {
        destroy(w, true);
    } else if kind == 22 {
        if w.restore { w.wm_changed = true; }
        let a = low_int(event_buf[7]);
        let b = event_buf[7] >> 32;
        if a > 0 && b > 0 && (a != w.px || b != w.py) { emit(w, RESIZE, a, b, w.zoom) }
    } else if kind == 28 && event_buf[5] == wm_state {
        w.wm_changed = true;
    } else if kind == 33 && event_buf[5] == wm_protocols && low_int(event_buf[6]) == 32 && event_buf[7] == wm_delete {
        w.request_close();
    }
}

def pump() -> void {
    if target.os == "windows" { win_pump(); }
    else { x_pump(); }
}

def x_pump() -> void {
    if display == 0 { return; }
    // Drain a finite batch; input flooding must not starve a frame deadline.
    let p = ptr_addr(&event_buf[0]);
    let pending = x("XPending");
    let next = x("XNextEvent");
    for i in 0..4096 {
        // XPending reads the socket only after the local queue is empty.
        if display == 0 || dl.call1(pending, display) == 0 { break }
        dl.call2(next, display, p);
        if input_method != 0 && dl.call2(x("XFilterEvent"), p, 0) != 0 { continue }
        let kind = low_int(event_buf[0]);
        if kind == 34 { dl.call1(x("XRefreshKeyboardMapping"), p); continue }
        for w in windows {
            if w.handle != 0 && event_buf[4] == w.handle { dispatch(w, kind); break }
        }
    }
    // A burst of property changes can end with DestroyNotify. Coalesce
    // reads and never query a window destroyed in this batch.
    for w in windows {
        if w.wm_changed { w.wm_changed = false; update_fullscreen(w); }
    }
}

/** Take the next event for this window only, without waiting. Pumping native
events here also queues events for other windows, never consuming theirs. */
def (w: Window) poll() -> Event? {
    if w.closed { return none }
    if w.next_event >= len(w.events) {
        if managed { return none }
        if len(w.pending) == 0 { pump() }
        if len(w.pending) == 0 { return none }
        w.events = w.pending;
        w.pending = [];
        w.next_event = 0;
    }
    let event = w.events[w.next_event];
    w.next_event++;
    some(event)
}

/** Schedule a redraw. Repeated calls coalesce, including while suspended. */
def (w: Window) invalidate() -> void { if !w.closed { w.dirty = true; } }

/** Request one later redraw. Each window retains its earliest pending deadline. */
def (w: Window) invalidate_after(ms: long) -> void {
    if w.closed { return; }
    if ms <= 0 { w.invalidate(); return; }
    let due = clock_us() + min(ms, 2147483647) * 1000;
    if w.deadline == 0 || due < w.deadline { w.deadline = due; }
}

/** Wait for any window's input or requested redraw, at most timeout_ms. No
events are consumed. Negative means unbounded; an idle headless-only registry
with neither a timer nor a finite timeout has no wake source and returns false. */
def wait(timeout_ms = -1) -> bool {
    if managed { return false }
    let until = timeout_ms < 0 ? 0 : clock_us() + min(timeout_ms, 2147483647) * 1000;
    while len(windows) != 0 {
        pump();
        let now = clock_us();
        let wake = until;
        let native = false;
        for w in windows {
            if w.handle != 0 { native = true; }
            if len(w.pending) > 0 { return true }
            if w.suspended { continue }
            if w.dirty || (w.deadline != 0 && w.deadline <= now) { return true }
            if w.deadline != 0 && (wake == 0 || w.deadline < wake) { wake = w.deadline; }
        }
        if len(windows) == 0 || (until != 0 && now >= until) { return false }
        let delay = wake == 0 ? -1 : (wake - now + 999) / 1000;
        if !native {
            if delay < 0 { return false }
            sleep(delay);
        } else if target.os == "windows" {
            if !win_wait(delay) { return false }
        } else if !x_wait(delay) { return false }
    }
    false
}

// Sleep until input or the delay. False means the connection failed.
def x_wait(delay: long) -> bool {
    // A synchronous property read may have queued more Xlib events.
    if dl.call1(x("XPending"), display) != 0 { return true }
    let fd = dl.call1(x("XConnectionNumber"), display);
    let pfd: [long; 1] = [fd | (1 << 32)];
    let n = os_call("y_os_poll", &pfd[0], 1, delay);
    n >= 0 || n == -4
}

/** Begin one manual turn, blocking until input, invalidation or a deadline.
Read `w.events` once (or drain `w.poll()`), render if `w.redraw`, and close
windows explicitly. Returns false on timeout or when nothing can wake the loop. */
def frame(timeout_ms = -1) -> bool {
    if !wait(timeout_ms) { return false }
    let now = clock_us();
    for w in windows {
        if len(w.pending) != 0 {
            w.events = w.pending;
            w.pending = [];
        } else if len(w.events) != 0 { w.events = []; }
        w.next_event = 0;
        if !w.suspended && w.deadline != 0 && now >= w.deadline {
            w.deadline = 0;
            w.dirty = true;
        }
        w.redraw = w.dirty && !w.suspended;
        if w.redraw { w.dirty = false; }
    }
    true
}

/** Nonblocking `frame(0)`. */
def poll() -> bool { frame(0) }

/** Drive all registered windows on this thread. Each ready window gets one
callback per turn. A close request closes it after the callback unless canceled.
Callbacks may add or close windows but cannot start a nested pump. */
def run(callback: (Window) -> void) -> void {
    while frame() {
        managed = true;
        let batch = windows[:];
        for w in batch {
            if w.closed || (!w.redraw && len(w.events) == 0) { continue }
            callback(w);
            // A new request, including one made after cancel_close in this
            // callback, still needs its own turn before automatic teardown.
            if w.close_requested {
                let delivered = true;
                for event in w.pending { if event.kind == CLOSE { delivered = false; break } }
                if delivered { w.close() }
            }
        }
        managed = false;
    }
}
