// std/ui/ui_wayland.y -- a native Wayland window. SDL2 is used only as the
// platform glue (libSDL2-2.0.so.0 through ui_dl.y), forced to its "wayland"
// video driver; the compositor connection, clipboard, cursors, IME rectangle
// and high-DPI surface sizes stay native Wayland, never XWayland.
//
// Software frames copy the damaged tiles to the window surface and commit
// them in one operation. With a GPU, SDL owns an OpenGL ES 3
// context and ui_gles.y draws into it; swap() presents the frame.
import std.env;
import ui_mem as mem;
import ui_event as ev;
import std.syslib as dl;
import ui_gles as gles;
import ui_paint as paint;

export { open, alive, has_gpu, pump, wait, present, swap, close, set_title, set_cursor, type_at, copy, paste, dropped_files, open_url };

const LIB = "libSDL2-2.0.so.0";

// SDL2 entry points we require: every 2.0 release has them.
const InitSubSystem = 0;
const Quit = 1;
const SetHint = 2;
const GetCurrentVideoDriver = 3;
const CreateWindow = 4;
const DestroyWindow = 5;
const SetWindowTitle = 6;
const GetWindowSize = 7;
const GetWindowSurface = 8;
const UpdateWindowSurfaceRects = 9;
const PollEvent = 10;
const WaitEventTimeout = 11;
const GetVersion = 12;
const ConvertPixels = 13;

// optional entry points: an old SDL2 simply lacks the newer ones
const GetWindowSizeInPixels = 33;
const GLSetAttribute = 14;
const GLCreateContext = 15;
const GLDeleteContext = 16;
const GLGetDrawableSize = 17;
const GLSetSwapInterval = 18;
const GLSwapWindow = 19;
const GLResetAttributes = 20;
const StartTextInput = 21;
const StopTextInput = 22;
const SetTextInputRect = 23;
const CreateSystemCursor = 24;
const SetCursor = 25;
const FreeCursor = 26;
const SetClipboardText = 27;
const GetClipboardText = 28;
const SDLFree = 29;
const GetModState = 30;
const OpenURL = 31;
const SetHintPriority = 32;

const REQUIRED = "SDL_InitSubSystem SDL_Quit SDL_SetHint SDL_GetCurrentVideoDriver SDL_CreateWindow SDL_DestroyWindow SDL_SetWindowTitle SDL_GetWindowSize SDL_GetWindowSurface SDL_UpdateWindowSurfaceRects SDL_PollEvent SDL_WaitEventTimeout SDL_GetVersion SDL_ConvertPixels";

// SDL_Event is a 56-byte union; all offsets below are checked against the
// SDL 2.32 headers (sdl2-compat uses the same ABI).
let F: [long; 40] = [0; 40];
let A: [long; 12] = [0; 12];
let EVENT: [long; 8] = [0; 8];
let SZ: [long; 4] = [0; 4];
let RECT: [long; 2] = [0; 2];
let DAMAGE: [long; 512] = [0; 512];     // up to 256 SDL_Rects from ui_paint
let VER: [byte; 8] = [0; 8];
let CURSORS: [long; 8] = [0; 8];
let CLIP: [byte] = [];
let DROP: [byte] = [];                  // received paths, each followed by NUL
let drop_n = 0;
let BATCH: [byte] = [];                 // paths between SDL_DROPBEGIN and SDL_DROPCOMPLETE
let batch_n = 0;
let batching = false;
const DROP_MAX = 4194304;
const DROP_PATH_MAX = 65536;

let win = 0;                            // SDL_Window
let ctx = 0;                            // SDL_GLContext
let surf = 0;                           // software window SDL_Surface
let up = false;
let gpu = false;
let win_w = 0;                          // window size in screen (logical) coordinates
let win_h = 0;
let pix_w = 0;                          // drawable size in device pixels
let pix_h = 0;
let scale = 64;                         // device pixels per logical pixel, in 1/64
let last_w = -1;
let last_h = -1;
let last_s = -1;
let shape = -1;
let text_on = false;
let text_valid = false;
let text_x = 0;
let text_y = 0;
let text_w = 0;
let text_h = 0;
let ptr_x = 0;                          // pointer in device pixels, the last seen place
let ptr_y = 0;
let wx = 0.0;                           // fractional wheel remainder, 1/64 logical pixels
let wy = 0.0;
let cur_mods = 0;
let close_sent = false;
let vmajor = 2;
let vminor = 0;

def alive() -> bool { up }
def has_gpu() -> bool { gpu }

def call(fn: long, a = 0, b = 0, c = 0, d = 0, e = 0, g = 0) -> long {
    A[0] = a;
    A[1] = b;
    A[2] = c;
    A[3] = d;
    A[4] = e;
    A[5] = g;
    dl.call(fn, &A[0], 6)
}

def s32(v: long) -> long { let x = v & 0xffffffff; x >= 0x80000000 ? x - 0x100000000 : x }
def i32_at(p: long) -> long { s32(mem.load32(p)) }

def cstr_eq(p: long, s: str) -> bool {
    if p == 0 { return false }
    let n = len(s);
    for i in 0..n { if mem.load8(p + i) != s[i] as long { return false } }
    mem.load8(p + n) == 0
}

def ver_at_least(maj: long, min: long) -> bool { vmajor > maj || (vmajor == maj && vminor >= min) }

// ---------------------------------------------------------------- loading ----

def load_optional() -> void {
    F[GetWindowSizeInPixels] = dl.sym(LIB, "SDL_GetWindowSizeInPixels");
    F[GLSetAttribute] = dl.sym(LIB, "SDL_GL_SetAttribute");
    F[GLCreateContext] = dl.sym(LIB, "SDL_GL_CreateContext");
    F[GLDeleteContext] = dl.sym(LIB, "SDL_GL_DeleteContext");
    F[GLGetDrawableSize] = dl.sym(LIB, "SDL_GL_GetDrawableSize");
    F[GLSetSwapInterval] = dl.sym(LIB, "SDL_GL_SetSwapInterval");
    F[GLSwapWindow] = dl.sym(LIB, "SDL_GL_SwapWindow");
    F[GLResetAttributes] = dl.sym(LIB, "SDL_GL_ResetAttributes");
    F[StartTextInput] = dl.sym(LIB, "SDL_StartTextInput");
    F[StopTextInput] = dl.sym(LIB, "SDL_StopTextInput");
    F[SetTextInputRect] = dl.sym(LIB, "SDL_SetTextInputRect");
    F[CreateSystemCursor] = dl.sym(LIB, "SDL_CreateSystemCursor");
    F[SetCursor] = dl.sym(LIB, "SDL_SetCursor");
    F[FreeCursor] = dl.sym(LIB, "SDL_FreeCursor");
    F[SetClipboardText] = dl.sym(LIB, "SDL_SetClipboardText");
    F[GetClipboardText] = dl.sym(LIB, "SDL_GetClipboardText");
    F[SDLFree] = dl.sym(LIB, "SDL_free");
    F[GetModState] = dl.sym(LIB, "SDL_GetModState");
    F[OpenURL] = dl.sym(LIB, "SDL_OpenURL");
    F[SetHintPriority] = dl.sym(LIB, "SDL_SetHintWithPriority");
}

def load_all() -> bool {
    let from = 0;
    let i = 0;
    for k in 0..len(REQUIRED) + 1 {
        if k == len(REQUIRED) || REQUIRED[k] == ' ' {
            F[i] = dl.sym(LIB, REQUIRED[from:k]);
            if F[i] == 0 { return false }
            i++;
            from = k + 1;
        }
    }
    load_optional();
    true
}

def set_hints() -> void {
    // SDL2 spells the driver hint without the second underscore; SDL3 (and
    // sdl2-compat) uses SDL_VIDEO_DRIVER, which also overrides SDL3's
    // XWayland fallback on compositors without fifo-v1.
    call(F[SetHint], dl.cstr("SDL_VIDEODRIVER"), dl.cstr("wayland"));
    call(F[SetHint], dl.cstr("SDL_VIDEO_DRIVER"), dl.cstr("wayland"));
    // sdl2-compat defaults this to 1 (1:1 pixels, ignoring DPI) during init;
    // a DPI-aware UI overrides it unless the user set it explicitly.
    if (env.get("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY") ?? "") == "" {
        if F[SetHintPriority] != 0 {
            call(F[SetHintPriority], dl.cstr("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY"), dl.cstr("0"), 2);
        } else {
            call(F[SetHint], dl.cstr("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY"), dl.cstr("0"));
        }
    }
    call(F[SetHint], dl.cstr("SDL_NO_SIGNAL_HANDLERS"), dl.cstr("1"));
    call(F[SetHint], dl.cstr("SDL_VIDEO_ALLOW_SCREENSAVER"), dl.cstr("1"));
    call(F[SetHint], dl.cstr("SDL_IME_SHOW_UI"), dl.cstr("1"));
    // split long text commits instead of truncating them (no leaking edit events)
    if F[SDLFree] != 0 { call(F[SetHint], dl.cstr("SDL_IME_SUPPORT_EXTENDED_TEXT"), dl.cstr("1")); }
}

def read_version() -> void {
    if F[GetVersion] == 0 { return }
    dl.call1(F[GetVersion], ptr_addr(&VER[0]));
    if VER[0] as long != 0 {
        vmajor = VER[0] as long;
        vminor = VER[1] as long;
    }
}

// ------------------------------------------------------------ size/scale ----

// Ask SDL for the logical window size and the real drawable size, then keep
// the two in step. For software windows the window surface is authoritative:
// whatever it holds is exactly what present() can fill.
def measure(use_gl: bool) -> void {
    if win == 0 { return }
    let p = ptr_addr(&SZ[0]);
    call(F[GetWindowSize], win, p, p + 4);
    let lw = i32_at(p);
    let lh = i32_at(p + 4);
    let pw = 0;
    let ph = 0;
    if !use_gl {
        if surf == 0 { surf = call(F[GetWindowSurface], win); }
        if surf != 0 {
            pw = i32_at(surf + 16);
            ph = i32_at(surf + 20);
        }
    }
    if (pw <= 0 || ph <= 0) && use_gl && F[GLGetDrawableSize] != 0 {
        call(F[GLGetDrawableSize], win, p + 8, p + 12);
        pw = i32_at(p + 8);
        ph = i32_at(p + 12);
    }
    if (pw <= 0 || ph <= 0) && F[GetWindowSizeInPixels] != 0 {
        call(F[GetWindowSizeInPixels], win, p + 8, p + 12);
        pw = i32_at(p + 8);
        ph = i32_at(p + 12);
    }
    if lw <= 0 || lh <= 0 {
        lw = pw > 0 ? pw : 1;
        lh = ph > 0 ? ph : 1;
    }
    if pw <= 0 || ph <= 0 {
        pw = lw;
        ph = lh;
    }
    win_w = lw;
    win_h = lh;
    pix_w = pw;
    pix_h = ph;
    let s = (pw * 64 + lw / 2) / lw;
    if s < 16 { s = 16 }
    if s > 512 { s = 512 }
    scale = s;
}

def emit_resize() -> void {
    if pix_w == last_w && pix_h == last_h && scale == last_s { return }
    last_w = pix_w;
    last_h = pix_h;
    last_s = scale;
    ev.push(ev.RESIZE, pix_w, pix_h, scale);
    text_valid = false;
}

// The window changed size or scale: the old software surface is gone.
def sync_size() -> void {
    if win == 0 { return }
    if !gpu { surf = 0; }
    measure(gpu);
    emit_resize();
}

// Window coordinates (logical) and device pixels.
def px_x(v: long) -> long { win_w > 0 ? v * pix_w / win_w : v }
def px_y(v: long) -> long { win_h > 0 ? v * pix_h / win_h : v }

// ---------------------------------------------------------------- opening ----

def reset_gl_attrs() -> void {
    if F[GLResetAttributes] != 0 { dl.call0(F[GLResetAttributes]); }
}

// Try an ES 3 context on a GL window; false leaves no SDL window or context.
def try_gpu(title: str, w: long, h: long, force: bool) -> bool {
    if F[GLSetAttribute] == 0 || F[GLCreateContext] == 0 || F[GLDeleteContext] == 0 || F[GLSwapWindow] == 0 { return false }
    call(F[GLSetAttribute], 21, 4);     // SDL_GL_CONTEXT_PROFILE_MASK = ES
    call(F[GLSetAttribute], 17, 3);     // major
    call(F[GLSetAttribute], 18, 0);     // minor
    call(F[GLSetAttribute], 0, 8);      // red
    call(F[GLSetAttribute], 1, 8);      // green
    call(F[GLSetAttribute], 2, 8);      // blue
    call(F[GLSetAttribute], 3, 0);      // no alpha: an opaque window
    call(F[GLSetAttribute], 5, 1);      // double buffered
    call(F[GLSetAttribute], 6, 0);      // no depth
    call(F[GLSetAttribute], 7, 0);      // no stencil
    win = call(F[CreateWindow], dl.cstr(title), 0x1fff0000, 0x1fff0000, w, h, 0x20 | 0x2000 | 2);
    if win == 0 { reset_gl_attrs(); return false }
    ctx = call(F[GLCreateContext], win);
    if ctx == 0 {
        reset_gl_attrs();
        call(F[DestroyWindow], win);
        win = 0;
        return false
    }
    if F[GLSetSwapInterval] != 0 { call(F[GLSetSwapInterval], 1); }
    measure(true);
    if !gles.open_current(pix_w, pix_h, force) {
        call(F[GLDeleteContext], ctx);
        ctx = 0;
        reset_gl_attrs();
        call(F[DestroyWindow], win);
        win = 0;
        return false
    }
    true
}

def open_software(title: str, w: long, h: long) -> bool {
    win = call(F[CreateWindow], dl.cstr(title), 0x1fff0000, 0x1fff0000, w, h, 0x20 | 0x2000);
    if win == 0 { return false }
    surf = call(F[GetWindowSurface], win);
    if surf == 0 {
        call(F[DestroyWindow], win);
        win = 0;
        return false
    }
    measure(false);
    true
}

/** Open a native Wayland window, w x h logical pixels. False without Wayland. */
def open(title: str, w: long, h: long, prefer_gpu: bool, force_gpu: bool) -> bool {
    if up { return false }
    if !dl.ready() || !load_all() { return false }
    set_hints();
    if call(F[InitSubSystem], 0x20) != 0 {
        call(F[Quit]);
        return false
    }
    if !cstr_eq(call(F[GetCurrentVideoDriver]), "wayland") {
        call(F[Quit]);
        return false
    }
    read_version();
    gpu = false;
    ctx = 0;
    win = 0;
    surf = 0;
    let ok = false;
    if prefer_gpu && try_gpu(title, w, h, force_gpu) {
        gpu = true;
        ok = true;
    }
    if !ok { ok = open_software(title, w, h); }
    if !ok {
        call(F[Quit]);
        return false
    }
    up = true;
    last_w = -1;
    last_h = -1;
    last_s = -1;
    shape = -1;
    close_sent = false;
    cur_mods = 0;
    ptr_x = 0;
    ptr_y = 0;
    wx = 0.0;
    wy = 0.0;
    text_valid = false;
    text_on = false;
    drop_n = 0;
    batch_n = 0;
    batching = false;
    if F[StartTextInput] != 0 {
        dl.call0(F[StartTextInput]);
        text_on = true;
    }
    emit_resize();
    true
}

def close() -> void {
    if !up && win == 0 { return }
    if gpu {
        gles.close();
        if ctx != 0 && F[GLDeleteContext] != 0 { call(F[GLDeleteContext], ctx); }
        ctx = 0;
        gpu = false;
    }
    if text_on && F[StopTextInput] != 0 { dl.call0(F[StopTextInput]); }
    text_on = false;
    text_valid = false;
    if win != 0 && F[DestroyWindow] != 0 { call(F[DestroyWindow], win); }
    win = 0;
    surf = 0;
    for i in 0..8 {
        let c = CURSORS[i];
        if c > 0 && F[FreeCursor] != 0 { call(F[FreeCursor], c); }
        CURSORS[i] = 0;
    }
    shape = -1;
    drop_n = 0;
    batch_n = 0;
    batching = false;
    if F[Quit] != 0 { call(F[Quit]); }
    up = false;
}

// ---------------------------------------------------------------- drop ----

def cstr_len(p: long, limit: long) -> long {
    let i = 0;
    while i < limit {
        if mem.load8(p + i) == 0 { return i; }
        i++;
    }
    return -1;
}

def add_path(buf: [byte], n: long, p: long, len: long) -> long {
    if len <= 0 || n + len + 1 > DROP_MAX { return -1; }
    mem.room(buf, n + len + 1);
    let at = mem.addr(buf);
    for i in 0..len { mem.store8(at + n + i, mem.load8(p + i)); }
    mem.store8(at + n + len, 0);
    return n + len + 1;
}

def add_block(buf: [byte], n: long, src: [byte], m: long) -> long {
    if m <= 0 { return n; }
    if n + m > DROP_MAX { return -1; }
    mem.room(buf, n + m);
    let to = mem.addr(buf);
    let from = mem.addr(src);
    for i in 0..m { mem.store8(to + n + i, mem.load8(from + i)); }
    return n + m;
}

def drop_event(t: long, base: long) -> void {
    let p = mem.peek(base + 8);
    if t == 0x1002 {
        // A new drag-and-drop set is beginning. Hold files until COMPLETE so a
        // multi-file drop reaches dropped_files() as one batch.
        batch_n = 0;
        batching = true;
    } else if t == 0x1003 {
        if batching {
            batching = false;
            if batch_n > 0 {
                let got = add_block(DROP, drop_n, BATCH, batch_n);
                batch_n = 0;
                if got >= 0 {
                    drop_n = got;
                    ev.push(ev.DROP);
                }
            }
        }
    } else if t == 0x1000 && p != 0 {
        let len = cstr_len(p, DROP_PATH_MAX);
        if len > 0 {
            if batching {
                let got = add_path(BATCH, batch_n, p, len);
                if got >= 0 { batch_n = got; }
            } else {
                let got = add_path(DROP, drop_n, p, len);
                if got >= 0 {
                    drop_n = got;
                    ev.push(ev.DROP);
                }
            }
        }
    }
    if p != 0 && F[SDLFree] != 0 { call(F[SDLFree], p); }
}

/** Local paths from files dropped onto the window since the last call. */
def dropped_files() -> [str] {
    if drop_n == 0 { return []; }
    let raw = DROP[0:drop_n];
    drop_n = 0;
    let out: [str] = [];
    let i = 0;
    let n = len(raw);
    while i < n {
        let start = i;
        while i < n && raw[i] != 0 { i++; }
        if i > start { out += from_bytes(raw[start:i]); }
        i += 1;
    };
    out
}

// ---------------------------------------------------------------- picture ----

/** Convert just the changed rectangles. SDL can rotate a surface's pixels
after presentation, so never retain the destination pointer between commits. */
def present(pixels: long, w: long, h: long) -> void {
    if surf == 0 { surf = call(F[GetWindowSurface], win); }
    if surf == 0 { paint.soft_forget(); return }
    let cols = min(w, i32_at(surf + 16));
    let rows = min(h, i32_at(surf + 20));
    let pitch = i32_at(surf + 24);
    let dst = mem.peek(surf + 32);
    let fmt = mem.peek(surf + 8);
    let bpp = mem.load8(fmt + 17);
    let count = 0;
    A[2] = 0x16161804;                   // SDL_PIXELFORMAT_XRGB8888
    A[4] = w * 4;
    A[5] = mem.load32(fmt);
    A[7] = pitch;
    for i in 0..paint.damage_count() {
        let x = paint.damage_x0(i);
        let y = paint.damage_y0(i);
        let cw = min(cols, paint.damage_x1(i)) - x;
        let ch = min(rows, paint.damage_y1(i)) - y;
        if cw <= 0 || ch <= 0 { continue }
        A[0] = cw;
        A[1] = ch;
        A[3] = pixels + (y * w + x) * 4;
        A[6] = dst + y * pitch + x * bpp;
        if s32(dl.call(F[ConvertPixels], &A[0], 8)) < 0 { paint.soft_forget(); return }
        DAMAGE[count * 2] = x | (y << 32);
        DAMAGE[count * 2 + 1] = cw | (ch << 32);
        count++;
    }
    if count > 0 && s32(call(F[UpdateWindowSurfaceRects], win, ptr_addr(&DAMAGE[0]), count)) < 0 {
        surf = 0;
        paint.soft_forget();
    }
}

/** Present the frame ui_gles.y drew into SDL's current OpenGL context. */
def swap() -> void {
    if up && gpu && win != 0 && ctx != 0 && F[GLSwapWindow] != 0 { call(F[GLSwapWindow], win); }
}

// ------------------------------------------------------------------ input ----

def mods_sdl(m: long) -> long {
    let r = 0;
    if m & 3 != 0 { r |= ev.SHIFT }
    if m & 0xc0 != 0 { r |= ev.CTRL }
    if m & 0x300 != 0 { r |= ev.ALT }
    if m & 0xc00 != 0 { r |= ev.SUPER }
    r
}

def mods_now() -> long {
    if F[GetModState] != 0 { return mods_sdl(call(F[GetModState]) & 0xffff) }
    cur_mods
}

def vk_scan(s: long) -> long {
    if s >= 4 && s <= 29 { return s + 61 }          // A..Z
    if s >= 30 && s <= 38 { return s + 19 }         // 1..9
    if s == 39 { return 48 }                        // 0
    if s >= 58 && s <= 69 { return 112 + s - 58 }   // F1..F12
    if s >= 89 && s <= 97 { return s + 8 }          // keypad 1..9
    if s >= 104 && s <= 115 { return 124 + s - 104 } // F13..F24
    match s {
        44 => 32, 45 => 189, 46 => 187, 47 => 219, 48 => 221, 49 => 220,
        51 => 186, 52 => 222, 53 => 192, 54 => 188, 55 => 190, 56 => 191,
        57 => 20, 70 => 44, 71 => 145, 72 => 19,
        73 => 45, 74 => 36, 75 => 33, 76 => 46, 77 => 35, 78 => 34,
        79 => 39, 80 => 37, 81 => 40, 82 => 38,
        83 => 144, 84 => 111, 85 => 106, 86 => 109, 87 => 107, 88 => 13,
        98 => 96, 99 => 110, 101 => 93, 103 => 187,
        224 => 17, 228 => 17, 225 => 16, 229 => 16, 226 => 18, 230 => 18,
        227 => 91, 231 => 92,
        _ => 0
    }
}

// SDL's key symbol is the unmodified character of the key, as X11's keysyms
// are; Windows virtual-key numbers are what ui expects everywhere.
def vk_of(sym: long, scan: long) -> long {
    if sym >= 97 && sym <= 122 { return sym - 32 }
    if sym >= 48 && sym <= 57 || sym >= 65 && sym <= 90 || sym == 32 { return sym }
    let v = match sym {
        8 => 8, 9 => 9, 13 => 13, 27 => 27, 127 => 46,
        39 => 222, 44 => 188, 45 => 189, 46 => 190, 47 => 191,
        59 => 186, 61 => 187, 91 => 219, 92 => 220, 93 => 221, 96 => 192,
        _ => 0
    };
    if v != 0 { return v }
    if sym & 0x40000000 != 0 { return vk_scan(sym & 0x3fffffff) }
    vk_scan(scan)
}

def key_event(base: long, down: bool) -> void {
    let scan = i32_at(base + 16);
    let sym = mem.load32(base + 20);
    let mod = mem.load32(base + 24) & 0xffff;
    let repeat = mem.load8(base + 13) != 0;
    let vk = vk_of(sym, scan);
    let m = mods_sdl(mod);
    let bit = vk == 16 ? ev.SHIFT : vk == 17 ? ev.CTRL : vk == 18 ? ev.ALT : (vk == 91 || vk == 92) ? ev.SUPER : 0;
    if down { m |= bit; } else { m = m & ~bit; }
    cur_mods = m;
    if vk != 0 { ev.push(ev.KEY, vk, down ? 1 : 0, m, down && repeat ? 1 : 0); }
}

// SDL_TextInputEvent.text: up to 32 bytes of whole UTF-8 code points.
def text_event(base: long) -> void {
    let p = base + 12;
    let i = 0;
    while i < 32 {
        let b0 = mem.load8(p + i);
        if b0 == 0 { break }
        let cp = 0;
        let n = 1;
        if b0 < 0x80 { cp = b0; }
        else if b0 >= 0xc2 && b0 < 0xe0 { cp = b0 & 0x1f; n = 2; }
        else if b0 >= 0xe0 && b0 < 0xf0 { cp = b0 & 0x0f; n = 3; }
        else if b0 >= 0xf0 && b0 < 0xf5 { cp = b0 & 0x07; n = 4; }
        else { i++; continue; }
        if i + n > 32 { break }
        let ok = true;
        let k = 1;
        while k < n {
            let c = mem.load8(p + i + k);
            if c < 0x80 || c >= 0xc0 { ok = false; }
            else { cp = (cp << 6) | (c & 0x3f); }
            k++;
        }
        if ok && cp >= 32 && cp != 127 && cp <= 0x10ffff && !(cp >= 0xd800 && cp < 0xe000) {
            ev.push(ev.TEXT, cp, mods_now());
        }
        i += n;
    }
}

def motion_event(base: long) -> void {
    let x = px_x(i32_at(base + 20));
    let y = px_y(i32_at(base + 24));
    ptr_x = x;
    ptr_y = y;
    ev.push(ev.MOVE, x, y);
}

def button_event(base: long, down: bool) -> void {
    let b = mem.load8(base + 16);
    let btn = b == 1 ? ev.LEFT : b == 2 ? ev.MIDDLE : b == 3 ? ev.RIGHT : 0;
    let x = px_x(i32_at(base + 20));
    let y = px_y(i32_at(base + 24));
    ptr_x = x;
    ptr_y = y;
    if btn != 0 { ev.push(ev.BUTTON, x, y, btn, down ? 1 : 0); }
}

def wheel_event(base: long) -> void {
    let ix = i32_at(base + 16);
    let iy = i32_at(base + 20);
    let fx = 0.0;
    let fy = 0.0;
    if ver_at_least(2, 18) {
        let qx: *f32 = ptr_from(base + 28);
        let qy: *f32 = ptr_from(base + 32);
        let vx = *qx;
        let vy = *qy;
        fx = vx as float;
        fy = vy as float;
    }
    if fx == 0.0 && fy == 0.0 {
        fx = ix as float;
        fy = iy as float;
    }
    let x = ptr_x;
    let y = ptr_y;
    if ver_at_least(2, 26) {
        x = px_x(i32_at(base + 36));
        y = px_y(i32_at(base + 40));
        ptr_x = x;
        ptr_y = y;
    }
    wx += fx * 3584.0;
    wy += -fy * 3584.0;
    let dx = wx as long;
    let dy = wy as long;
    if dx != 0 || dy != 0 {
        wx -= dx as float;
        wy -= dy as float;
        ev.push(ev.WHEEL, x, y, dx, dy);
    }
}

def window_event(base: long) -> void {
    let e = mem.load8(base + 12);
    if e == 5 || e == 6 { sync_size(); }
    else if e == 1 || e == 3 || e == 9 { ev.push(ev.EXPOSE); }
    else if e == 11 {
        ptr_x = -1;
        ptr_y = -1;
        ev.push(ev.MOVE, -1, -1);
    } else if e == 12 { ev.push(ev.FOCUS, 1); }
    else if e == 13 { ev.push(ev.FOCUS, 0); }
    else if e == 14 {
        close_sent = true;
        ev.push(ev.CLOSE);
    }
}

def dispatch_event() -> void {
    let base = ptr_addr(&EVENT[0]);
    let t = mem.load32(base);
    if t == 0x100 {
        if !close_sent { close_sent = true; ev.push(ev.CLOSE); }
    } else if t == 0x200 { window_event(base); }
    else if t == 0x300 || t == 0x301 { key_event(base, t == 0x300); }
    else if t == 0x303 { text_event(base); }
    else if t == 0x305 {
        // SDL_TextEditingExtEvent carries a heap string we do not use
        let p = mem.peek(base + 16);
        if p != 0 && F[SDLFree] != 0 { call(F[SDLFree], p); }
    } else if t == 0x400 { motion_event(base); }
    else if t == 0x401 || t == 0x402 { button_event(base, t == 0x401); }
    else if t == 0x403 { wheel_event(base); }
    else if t >= 0x1000 && t <= 0x1003 { drop_event(t, base); }
}

/** Move every waiting Wayland event into the ui event queue. */
def pump() -> void {
    if !up { return }
    let base = ptr_addr(&EVENT[0]);
    let guard = 0;
    while guard < 4096 && s32(call(F[PollEvent], base)) > 0 {
        dispatch_event();
        guard++;
    }
}

/** Sleep until input arrives, at most `ms`; -1 sleeps one frame like X11. */
def wait(ms: long) -> void {
    if !up || F[WaitEventTimeout] == 0 { return }
    let t = ms < 0 ? 8 : ms;
    if t > 2000000000 { t = 2000000000 }
    // With a NULL event SDL3/sdl2-compat consumes and drops the waiting event.
    let base = ptr_addr(&EVENT[0]);
    if s32(call(F[WaitEventTimeout], base, t)) > 0 { dispatch_event(); }
}

// --------------------------------------------------------- window extras ----

def set_title(s: str) -> void {
    if up && F[SetWindowTitle] != 0 { call(F[SetWindowTitle], win, dl.cstr(s)); }
}

/** 0 arrow, 1 hand, 2 text, 3 left-right, 4 up-down, 5 move, 6 not allowed. */
def set_cursor(i: long) -> void {
    if !up || F[CreateSystemCursor] == 0 || F[SetCursor] == 0 { return }
    let k = i < 0 || i > 6 ? 0 : i;
    if k == shape { return }
    let c = CURSORS[k];
    if c == 0 {
        let id = match k { 1 => 11, 2 => 1, 3 => 7, 4 => 8, 5 => 9, 6 => 10, _ => 0 };
        c = call(F[CreateSystemCursor], id);
        CURSORS[k] = c != 0 ? c : -1;
    }
    if c > 0 { call(F[SetCursor], c); }
    shape = k;
}

/** The device-pixel rectangle of the focused text field, 0 x 0 when none. */
def type_at(x: long, y: long, ww: long, hh: long) -> void {
    if !up { return }
    if ww <= 0 {
        // Keep text input active: ui also types characters that are not in a
        // text field (for example a "?" shortcut). Just clear the IME anchor.
        if text_valid && F[SetTextInputRect] != 0 {
            let z = ptr_addr(&RECT[0]);
            mem.store32(z, 0);
            mem.store32(z + 4, 0);
            mem.store32(z + 8, 0);
            mem.store32(z + 12, 0);
            call(F[SetTextInputRect], z);
        }
        text_valid = false;
        return
    }
    if F[StartTextInput] == 0 || F[SetTextInputRect] == 0 { return }
    let lx = x;
    let ly = y;
    let lw = ww;
    let lh = hh;
    if win_w > 0 && pix_w > 0 { lx = x * win_w / pix_w; lw = ww * win_w / pix_w; }
    if win_h > 0 && pix_h > 0 { ly = y * win_h / pix_h; lh = hh * win_h / pix_h; }
    if !text_valid || lx != text_x || ly != text_y || lw != text_w || lh != text_h {
        let p = ptr_addr(&RECT[0]);
        mem.store32(p, lx & 0xffffffff);
        mem.store32(p + 4, ly & 0xffffffff);
        mem.store32(p + 8, lw & 0xffffffff);
        mem.store32(p + 12, lh & 0xffffffff);
        call(F[SetTextInputRect], p);
        text_x = lx;
        text_y = ly;
        text_w = lw;
        text_h = lh;
        text_valid = true;
    }
    if !text_on {
        dl.call0(F[StartTextInput]);
        text_on = true;
    }
}

/** Put n bytes of UTF-8 at p on the Wayland clipboard. */
def copy(p: long, n: long) -> void {
    if !up || F[SetClipboardText] == 0 { return }
    let m = min(max(n, 0), ev.PASTE_MAX);
    mem.room(CLIP, m + 1);
    let to = mem.addr(CLIP);
    for i in 0..m { mem.store8(to + i, mem.load8(p + i)); }
    mem.store8(to + m, 0);
    call(F[SetClipboardText], to);
}

/** Ask for the clipboard: the text arrives as one PASTE event. */
def paste() -> void {
    if !up || F[GetClipboardText] == 0 { return }
    let p = dl.call0(F[GetClipboardText]);
    if p == 0 { return }
    ev.paste_begin();
    let n = 0;
    while n < ev.PASTE_MAX {
        let c = mem.load8(p + n);
        if c == 0 { break }
        ev.paste_byte(c);
        n++;
    }
    if F[SDLFree] != 0 { call(F[SDLFree], p); }
    if n > 0 { ev.push(ev.PASTE); }
}

/** Open a URL with the desktop's handler (SDL_OpenURL, through xdg-open/portal). */
def open_url(url: str) -> void {
    if up && F[OpenURL] != 0 { call(F[OpenURL], dl.cstr(url)); }
}
