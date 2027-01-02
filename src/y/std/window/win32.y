// One Win32 class and thread queue for all std.window HWNDs. The runtime
// WndProc (arch/wgui.s) records messages, including synchronous ones, without
// reentering Y during a DLL call. Drain it after dispatch, not once per frame.
import std.syslib as dl;
import std.struct;

type WinState = { auto_scale: bool, tracking: bool, high: long, maximized: bool };
enum User {
    RegisterClassExW, DefWindowProcW, CreateWindowExW, DestroyWindow, ShowWindow,
    SetWindowTextW, SetWindowPos, GetWindowLongW, SetWindowLongW, AdjustWindowRectEx,
    GetWindowRect, GetClientRect, MonitorFromWindow, GetMonitorInfoW, IsZoomed, IsIconic,
    IsWindowVisible, LoadCursorW, SetCursor, TrackMouseEvent, ScreenToClient, GetKeyState,
    SetCapture, GetCapture, ReleaseCapture, PeekMessageW, TranslateMessage, DispatchMessageW,
    MsgWaitForMultipleObjectsEx
}
const WIN_FRAME = 0x00cf0000; // WS_OVERLAPPEDWINDOW
const WIN_STYLE = WIN_FRAME | 0x06000000; // clip children and siblings
let user: { User => long } = {};
let win_class = 0;
let win_instance = 0;
let win_convert = 0;
let win_get_dpi = 0;
let win_system_dpi = 96;
let win_adjust_dpi = 0;
let win_ring: [long] = [];
let win_seen = 0;
let win_cursors: [long] = [];
// The pump is not reentrant; reuse its Win64 MSG and argument blocks even
// when a frame wakes only for an animation deadline.
let win_msg: [long; 6] = [0; 6];
let win_peek_args: [long; 6] = [0, 0, 0, 0, 1, 0];
let win_wait_args: [long; 6] = [0, 0, 0, 0x4ff, 4, 0];

def win_wide(s: str) -> [byte] {
    let src = struct.cstr(s);
    let out = struct.zeros((len(s) + 1) * 2);
    let args: [long; 6] = [65001, 0, ptr_addr(&src[0]), -1, ptr_addr(&out[0]), len(s) + 1];
    dl.call(win_convert, &args[0], 6);
    out
}

def win_init() -> bool {
    if win_class != 0 {
        // A previous std.ui event loop may have bound its own ring.
        if !references { os_call("y_os_gui_wndproc", &win_ring[0], user[User.DefWindowProcW]!); }
        return true
    }
    for entry in User.cases {
        let fn = dl.sym("user32.dll", entry.name());
        if !fn { return false }
        user[entry] = fn;
    }
    let module = dl.sym("kernel32.dll", "GetModuleHandleW");
    win_convert = dl.sym("kernel32.dll", "MultiByteToWideChar");
    if !module || !win_convert { return false }
    win_instance = dl.call1(module, 0);
    win_get_dpi = dl.sym("user32.dll", "GetDpiForWindow");
    win_adjust_dpi = dl.sym("user32.dll", "AdjustWindowRectExForDpi");
    let awareness = dl.sym("user32.dll", "SetProcessDpiAwarenessContext");
    if !awareness || !low_int(dl.call1(awareness, -4)) { // per-monitor v2
        let system = dl.sym("user32.dll", "SetProcessDPIAware");
        if system { dl.call0(system); }
    }
    if !win_get_dpi {
        let get_dc = dl.sym("user32.dll", "GetDC");
        let release = dl.sym("user32.dll", "ReleaseDC");
        let caps = dl.sym("gdi32.dll", "GetDeviceCaps");
        if get_dc && release && caps {
            let dc = dl.call1(get_dc, 0);
            if dc {
                win_system_dpi = low_int(dl.call2(caps, dc, 88)); // LOGPIXELSX
                dl.call2(release, 0, dc);
            }
        }
    }
    win_cursors = [];
    for id in [32512, 32649, 32513, 32515] {
        let cursor = dl.call2(user[User.LoadCursorW]!, 0, id);
        if !cursor { return false }
        win_cursors += cursor;
    }
    let ring: [long] = [0; 1544]; // 8 header words, 256 records of 6 words
    win_ring = ring;
    let proc = os_call("y_os_gui_wndproc", &win_ring[0], user[User.DefWindowProcW]!);
    if !proc { return false }
    let name = win_wide("YNativeWindow");
    let cls: [long; 10] = [0; 10]; // WNDCLASSEXW, CS_OWNDC keeps the WGL pixel format
    cls[0] = 80 | (0x20 << 32);
    cls[1] = proc;
    cls[3] = win_instance;
    cls[8] = ptr_addr(&name[0]);
    win_class = dl.call1(user[User.RegisterClassExW]!, ptr_addr(&cls[0])) & 0xffff;
    win_class != 0
}

def win_title(w: Window, title: str) -> bool {
    let text = win_wide(title);
    low_int(dl.call2(user[User.SetWindowTextW]!, w.handle, ptr_addr(&text[0]))) != 0
}

def win_dpi(hwnd: long) -> long {
    let dpi = win_get_dpi ? low_int(dl.call1(win_get_dpi, hwnd)) : win_system_dpi;
    dpi >= 48 && dpi <= 768 ? dpi : 96
}

def win_rect(start: long, end: long) -> Bounds {
    let x = low_int(start);
    let y = start >> 32;
    { x, y, width: low_int(end) - x, height: (end >> 32) - y, redirected: false }
}

def win_monitor(hwnd: long, work: bool) -> Bounds? {
    let monitor = dl.call2(user[User.MonitorFromWindow]!, hwnd, 2); // nearest
    let info: [long; 5] = [40, 0, 0, 0, 0];
    let p = ptr_addr(&info[0]);
    if !low_int(dl.call2(user[User.GetMonitorInfoW]!, monitor, p)) { return none }
    // MONITORINFO starts with a DWORD followed by two RECTs.
    let r: *i32 = ptr_from(p + (work ? 20 : 4));
    let x = *r as long;
    let y = *(r + 1) as long;
    some({ x, y, width: *(r + 2) as long - x, height: *(r + 3) as long - y, redirected: false })
}

def win_outer(hwnd: long, width: long, height: long) -> Bounds {
    let rc: [long; 2] = [0, width | (height << 32)];
    let args: [long; 6] = [ptr_addr(&rc[0]), WIN_STYLE, 0, 0, win_dpi(hwnd), 0];
    if !win_adjust_dpi || !low_int(dl.call(win_adjust_dpi, &args[0], 5)) {
        dl.call(user[User.AdjustWindowRectEx]!, &args[0], 4);
    }
    win_rect(rc[0], rc[1])
}

def win_position(hwnd: long, r: Bounds, flags: long) -> bool {
    // SWP_NOSENDCHANGING skips DefWindowProc's interactive minimum tracking
    // size for small programmatic drawables. Preserve activation and z-order.
    let args: [long; 7] = [hwnd, 0, r.x, r.y, r.width, r.height, flags | 0x414];
    low_int(dl.call(user[User.SetWindowPos]!, &args[0], 7)) != 0
}

def win_open(title: str, width: long, height: long, scale: long) -> Result<Window, Error> {
    if !win_init() { fail { message: "Win32 window class unavailable" } }
    win_drain();
    let text = win_wide(title);
    let args: [long; 12] = [0, win_class, ptr_addr(&text[0]), WIN_STYLE, 0x80000000, 0x80000000,
        640, 480, 0, 0, win_instance, 0];
    let hwnd = dl.call(user[User.CreateWindowExW]!, &args[0], 12);
    if !hwnd { fail { message: "cannot create Win32 window" } }
    let zoom = scale == 0 ? (win_dpi(hwnd) * 64 + 48) / 96 : scale;
    if !valid_size(width, height, zoom) {
        dl.call1(user[User.DestroyWindow]!, hwnd);
        fail { message: "invalid window size or scale" }
    }
    // Pick the initial monitor before converting logical dimensions. Keep the
    // title bar and the whole drawable reachable even on a small desktop.
    let r = win_outer(hwnd, pixels(width, zoom), pixels(height, zoom));
    let flags = 2; // SWP_NOMOVE
    if let some(area) = win_monitor(hwnd, true) {
        r.width = min(area.width, r.width);
        r.height = min(area.height, r.height);
        r.x = area.x + (area.width - r.width) / 2;
        r.y = area.y + (area.height - r.height) / 2;
        flags = 0;
    }
    let rc: [long; 2] = [0; 2];
    if !win_position(hwnd, r, flags) || !low_int(dl.call2(user[User.GetClientRect]!, hwnd, ptr_addr(&rc[0]))) {
        dl.call1(user[User.DestroyWindow]!, hwnd);
        fail { message: "cannot size Win32 window" }
    }
    win_drain(); // ignore creation-time WM_SIZEs, not messages for other HWNDs
    let w = create(title, width, height, zoom, hwnd);
    w.win = some({ auto_scale: scale == 0, tracking: false, high: 0, maximized: false });
    w.px = low_int(rc[1]);
    w.py = rc[1] >> 32;
    references++;
    win_visible(w, true);
    w
}

def win_destroy(w: Window, native_gone: bool) -> void {
    if !native_gone { dl.call1(user[User.DestroyWindow]!, w.handle); }
    references--;
    if !references { win_seen = win_ring[0]; }
}

def win_resize(w: Window, width: long, height: long) -> bool {
    if !win_position(w.handle, win_outer(w.handle, width, height), 2) { return false }
    win_drain();
    true
}

def win_suspended(w: Window, minimized: bool) -> void {
    let hidden = minimized || !low_int(dl.call1(user[User.IsWindowVisible]!, w.handle));
    if hidden != w.suspended { emit(w, SUSPEND, hidden ? 1 : 0) }
}

def win_visible(w: Window, visible: bool) -> void {
    let show = visible ? 5 : 0;
    if visible && low_int(dl.call1(user[User.IsIconic]!, w.handle)) { show = 9; } // SW_RESTORE
    dl.call2(user[User.ShowWindow]!, w.handle, show);
    win_drain();
    if !w.closed { win_suspended(w, low_int(dl.call1(user[User.IsIconic]!, w.handle)) != 0); }
}

// Borderless fullscreen keeps the HWND, its private DC and WGL context.
// Save client dimensions so resize() while fullscreen changes the restore size.
def win_fullscreen(w: Window, enabled: bool) -> void {
    if enabled == w.fullscreen { return; }
    let hwnd = w.handle;
    let state = w.win!;
    let style = dl.call2(user[User.GetWindowLongW]!, hwnd, -16) & 0xffffffff;
    if enabled {
        let some(monitor) = win_monitor(hwnd, false) else { return; }
        state.maximized = low_int(dl.call1(user[User.IsZoomed]!, hwnd)) != 0;
        if state.maximized { dl.call2(user[User.ShowWindow]!, hwnd, 9); }
        let rc: [long; 4] = [0; 4];
        if !low_int(dl.call2(user[User.GetWindowRect]!, hwnd, ptr_addr(&rc[0]))) { return; }
        if !low_int(dl.call2(user[User.GetClientRect]!, hwnd, ptr_addr(&rc[2]))) { return; }
        let saved = win_rect(rc[0], rc[1]);
        saved.width = low_int(rc[3]);
        saved.height = rc[3] >> 32;
        // Drop WS_MAXIMIZE as well as the frame; set WS_POPUP.
        dl.call3(user[User.SetWindowLongW]!, hwnd, -16, (style & ~(WIN_FRAME | 0x01000000)) | 0x80000000);
        if !win_position(hwnd, monitor, 0x20) { // SWP_FRAMECHANGED
            dl.call3(user[User.SetWindowLongW]!, hwnd, -16, style);
            return;
        }
        w.restore = some(saved);
    } else {
        let saved = w.restore!;
        let r = win_outer(hwnd, saved.width, saved.height);
        r.x = saved.x;
        r.y = saved.y;
        dl.call3(user[User.SetWindowLongW]!, hwnd, -16, (style & ~0x80000000) | WIN_STYLE);
        if !win_position(hwnd, r, 0x20) {
            dl.call3(user[User.SetWindowLongW]!, hwnd, -16, style);
            return;
        }
        w.restore = none;
        if state.maximized { dl.call2(user[User.ShowWindow]!, hwnd, 3); }
    }
    win_drain();
    if !w.closed { emit(w, FULLSCREEN, enabled ? 1 : 0); }
}

// A null class cursor lets each client choose its own shape. DefWindowProcW
// still owns the resizing cursors on the non-client frame.
def win_cursor(w: Window, cursor: long) -> void {
    if w.win!.tracking || w.buttons { dl.call1(user[User.SetCursor]!, win_cursors[cursor]); }
}

def win_button(w: Window, button: long, down: bool, lp: long) -> void {
    if down && !w.buttons { dl.call1(user[User.SetCapture]!, w.handle); }
    emit(w, BUTTON, lp as i16 as long, (lp >> 16) as i16 as long, button, down ? 1 : 0);
    if !w.buttons && dl.call0(user[User.GetCapture]!) == w.handle { dl.call0(user[User.ReleaseCapture]!); }
}

def win_text(w: Window, u: long) -> void {
    let state = w.win!;
    if u >= 0xd800 && u < 0xdc00 { state.high = u; return; }
    let cp = u;
    if u >= 0xdc00 && u < 0xe000 {
        if state.high == 0 { return; }
        cp = 0x10000 + ((state.high - 0xd800) << 10) + (u - 0xdc00);
    }
    state.high = 0;
    if cp >= 32 && cp != 127 { emit(w, TEXT, cp, w.mods); }
}

def win_key(w: Window, key: long, down: bool, repeat: bool) -> void {
    let bit = key == 16 ? SHIFT : key == 17 ? CTRL : key == 18 ? ALT : key == 91 || key == 92 ? SUPER : 0;
    let mods = down ? w.mods | bit : w.mods & ~bit;
    emit(w, KEY, key, down ? 1 : 0, mods, down && repeat ? 1 : 0);
}

def win_message(w: Window, msg: long, wp: long, lp: long, start: long, end: long) -> void {
    let state = w.win!;
    if msg == 0x200 { // WM_MOUSEMOVE
        if !state.tracking {
            let track: [long; 3] = [24 | (2 << 32), w.handle, 0]; // TME_LEAVE
            state.tracking = low_int(dl.call1(user[User.TrackMouseEvent]!, ptr_addr(&track[0]))) != 0;
        }
        win_cursor(w, w.cursor);
        emit(w, MOVE, lp as i16 as long, (lp >> 16) as i16 as long);
    } else if msg == 0x2a3 {
        state.tracking = false;
        if !w.buttons { emit(w, MOVE, -1, -1); }
    } else if msg == 0x215 { // WM_CAPTURECHANGED: end every outstanding drag
        for button in [LEFT, RIGHT, MIDDLE] {
            if w.buttons & button { emit(w, BUTTON, w.mouse_x, w.mouse_y, button, 0); }
        }
    } else if msg == 0x201 || msg == 0x202 { win_button(w, LEFT, msg == 0x201, lp); }
    else if msg == 0x204 || msg == 0x205 { win_button(w, RIGHT, msg == 0x204, lp); }
    else if msg == 0x207 || msg == 0x208 { win_button(w, MIDDLE, msg == 0x207, lp); }
    else if msg == 0x20a || msg == 0x20e {
        let point = (lp as i16 as long & 0xffffffff) | (((lp >> 16) as i16 as long) << 32);
        dl.call2(user[User.ScreenToClient]!, w.handle, ptr_addr(&point));
        let delta = (wp >> 16) as i16 as long;
        let step = delta * 56 * 64 / 120;
        emit(w, WHEEL, low_int(point), point >> 32, msg == 0x20e ? step : 0, msg == 0x20a ? -step : 0);
    } else if msg == 0x100 || msg == 0x101 || msg == 0x104 || msg == 0x105 {
        win_key(w, wp & 255, (msg & 1) == 0, (lp & 0x40000000) != 0);
    } else if msg == 0x102 { win_text(w, wp & 0xffff); }
    else if msg == 0x2e0 { // WM_DPICHANGED: rect copied by WndProc
        let dpi = wp & 0xffff;
        let zoom = (dpi * 64 + 48) / 96;
        if state.auto_scale && valid_scale(zoom) && zoom != w.zoom {
            emit(w, RESIZE, w.px, w.py, zoom);
            let r = win_rect(start, end);
            if !w.restore && r.width > 0 && r.height > 0 { win_position(w.handle, r, 0); }
        }
    } else if msg == 5 { // WM_SIZE
        win_suspended(w, wp == 1);
        let width = lp & 0xffff;
        let height = (lp >> 16) & 0xffff;
        if wp != 1 && width > 0 && height > 0 && (width != w.px || height != w.py) {
            emit(w, RESIZE, width, height, w.zoom);
        }
    } else if msg == 7 || msg == 8 {
        if msg == 8 {
            state.high = 0;
            if dl.call0(user[User.GetCapture]!) == w.handle { dl.call0(user[User.ReleaseCapture]!); }
        }
        emit(w, FOCUS, msg == 7 ? 1 : 0);
        if msg == 7 {
            // The key-down for a modifier held across a focus change was
            // delivered to a different HWND. Restore it before the first click.
            for key in [16, 17, 18, 91, 92] {
                if dl.call1(user[User.GetKeyState]!, key) & 0x8000 { win_key(w, key, true, false); }
            }
        }
    } else if msg == 15 { emit(w, EXPOSE); }
    else if msg == 16 { w.request_close(); }
    else if msg == 2 { destroy(w, true); }
}

def win_drain() -> void {
    while win_seen < win_ring[0] {
        // A modal sizing loop may have produced more than one ringful.
        win_seen = max(win_seen, win_ring[0] - 256);
        let i = 8 + (win_seen % 256) * 6;
        win_seen++;
        for w in windows {
            if w.handle && w.handle == win_ring[i] {
                win_message(w, win_ring[i + 1], win_ring[i + 2], win_ring[i + 3], win_ring[i + 4], win_ring[i + 5]);
                break
            }
        }
    }
}

def win_pump() -> void {
    if !references { return; }
    win_drain();
    let p = ptr_addr(&win_msg[0]);
    win_peek_args[0] = p;
    let peek = user[User.PeekMessageW]!;
    let dispatch = user[User.DispatchMessageW]!;
    for i in 0..4096 {
        if !references { break }
        let found = low_int(dl.call(peek, &win_peek_args[0], 5));
        // PeekMessage itself delivers synchronous SendMessage requests.
        if !found { win_drain(); break }
        let kind = low_int(win_msg[1]);
        if kind == 0x12 {
            for w in windows { if w.handle { w.request_close(); } }
            break
        }
        if kind == 0x100 || kind == 0x104 { dl.call1(user[User.TranslateMessage]!, p); }
        dl.call1(dispatch, p);
        win_drain();
    }
}

def win_wait(delay: long) -> bool {
    // QS_ALLINPUT | MWMO_INPUTAVAILABLE also wakes on already-seen input
    // after the pump's finite batch. A negative delay becomes INFINITE.
    win_wait_args[2] = delay;
    low_int(dl.call(user[User.MsgWaitForMultipleObjectsEx]!, &win_wait_args[0], 5)) != -1
}
