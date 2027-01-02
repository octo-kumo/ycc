// std/ui/ui_win32.y -- a window on Windows, through user32 and gdi32 (ui_dl.y).
//
// The runtime's window procedure copies messages into RING and never runs Y, so
// this file only reads them back after each dispatch. Per-monitor DPI, IMM32
// composition/candidate placement, mouse capture/leave, and the clipboard.
import ui_mem as mem;
import ui_event as ev;
import std.syslib as dl;

export { open, pump, wait, present, close, set_title, set_cursor, copy, paste, alive, hwnd, set_dark, type_at, open_url, reduced_motion, high_contrast };

let F: [long; 64] = [0; 64];
const RegisterClassExW = 0;
const CreateWindowExW = 1;
const DefWindowProcW = 2;
const ShowWindow = 3;
const PeekMessageW = 4;
const TranslateMessage = 5;
const DispatchMessageW = 6;
const DestroyWindow = 7;
const SetWindowTextW = 8;
const AdjustWindowRectEx = 9;
const GetDC = 10;
const LoadCursorA = 11;
const SetCapture = 12;
const ReleaseCapture = 13;
const GetKeyState = 14;
const ScreenToClient = 15;
const MsgWait = 16;
const SetCursor = 17;
const SetClassLongPtrW = 18;
const OpenClipboard = 19;
const CloseClipboard = 20;
const EmptyClipboard = 21;
const SetClipboardData = 22;
const GetClipboardData = 23;
const GlobalAlloc = 24;
const GlobalLock = 25;
const GlobalUnlock = 26;
const StretchDIBits = 27;
const MultiByteToWideChar = 28;
const WideCharToMultiByte = 29;
const GetModuleHandleA = 30;
const TrackMouseEvent = 31;
const GetDpiForWindow = 32;             // these three are optional
const SetProcessDpiAwarenessContext = 33;
const DwmSetWindowAttribute = 34;
const SetProcessDPIAware = 35;
const ReleaseDC = 36;
const UnregisterClassW = 37;
const SetWindowPos = 38;
const SystemParametersInfoW = 39;
const GetClientRect = 40;
const GlobalFree = 41;
const GetDeviceCaps = 42;
const SetProcessDpiAwareness = 43;
const ShellExecuteW = 44;
const ImmGetContext = 45;
const ImmReleaseContext = 46;
const ImmSetCompositionWindow = 47;
const ImmSetCandidateWindow = 48;
const ImmAssociateContext = 49;

let A: [long; 16] = [0; 16];
let RING: [long; 1544] = [0; 1544];     // 8 header quadwords, then 256 messages of 6
let seen = 0;
let MSG: [long; 8] = [0; 8];
let RC: [long; 4] = [0; 4];
let CLS: [long; 12] = [0; 12];
let BMI: [long; 8] = [0; 8];
let WIDE: [byte] = [];                  // UTF-16 scratch
WIDE = mem.zeros(65536);
let IME: [long; 8] = [0; 8];             // COMPOSITIONFORM + CANDIDATEFORM
let TME: [long; 3] = [0; 3];             // TRACKMOUSEEVENT
let HC: [long; 2] = [0; 2];              // BOOL / HIGHCONTRASTW
let win = 0;
let dc = 0;
let inst = 0;
let cls_name = 0;
let up = false;
let width = 0;
let height = 0;
let scale = 64;
let high = 0;                           // a pending UTF-16 high surrogate
let held = 0;
let shape = 0;
let tracking = false;
let last_x = 0;
let last_y = 0;
let ime_x = 0;
let ime_y = 0;
let ime_w = 0;
let ime_h = 0;
let ime_hold = 0;
let ime_detached = false;
let ime_told = false;

def alive() -> bool { up }
def hwnd() -> long { win }

def call(f: long, a = 0, b = 0, c = 0, d = 0) -> long {
    A[0] = a;
    A[1] = b;
    A[2] = c;
    A[3] = d;
    dl.call(F[f], &A[0], 4)
}

def load(i: long, lib: str, name: str) -> bool { F[i] = dl.sym(lib, name); F[i] != 0 }

let USER = "RegisterClassExW CreateWindowExW DefWindowProcW ShowWindow PeekMessageW TranslateMessage DispatchMessageW DestroyWindow SetWindowTextW AdjustWindowRectEx GetDC LoadCursorA SetCapture ReleaseCapture GetKeyState ScreenToClient MsgWaitForMultipleObjects SetCursor SetClassLongPtrW OpenClipboard CloseClipboard EmptyClipboard SetClipboardData GetClipboardData";

def load_all() -> bool {
    let from = 0;
    let i = 0;
    for k in 0..len(USER) + 1 {
        if k == len(USER) || USER[k] == ' ' {
            if !load(i, "user32.dll", USER[from:k]) { return false }
            i++;
            from = k + 1;
        }
    }
    load(GetDpiForWindow, "user32.dll", "GetDpiForWindow");
    load(SetProcessDpiAwarenessContext, "user32.dll", "SetProcessDpiAwarenessContext");
    load(SetProcessDPIAware, "user32.dll", "SetProcessDPIAware");
    load(DwmSetWindowAttribute, "dwmapi.dll", "DwmSetWindowAttribute");
    load(ReleaseDC, "user32.dll", "ReleaseDC");
    load(UnregisterClassW, "user32.dll", "UnregisterClassW");
    load(SetWindowPos, "user32.dll", "SetWindowPos");
    load(SystemParametersInfoW, "user32.dll", "SystemParametersInfoW");
    load(GetClientRect, "user32.dll", "GetClientRect");
    load(GlobalFree, "kernel32.dll", "GlobalFree");
    load(GetDeviceCaps, "gdi32.dll", "GetDeviceCaps");
    load(SetProcessDpiAwareness, "shcore.dll", "SetProcessDpiAwareness");
    load(ShellExecuteW, "shell32.dll", "ShellExecuteW");
    load(ImmGetContext, "imm32.dll", "ImmGetContext");
    load(ImmReleaseContext, "imm32.dll", "ImmReleaseContext");
    load(ImmSetCompositionWindow, "imm32.dll", "ImmSetCompositionWindow");
    load(ImmSetCandidateWindow, "imm32.dll", "ImmSetCandidateWindow");
    load(ImmAssociateContext, "imm32.dll", "ImmAssociateContext");
    load(TrackMouseEvent, "user32.dll", "TrackMouseEvent");
    load(GlobalAlloc, "kernel32.dll", "GlobalAlloc")
    && load(GlobalLock, "kernel32.dll", "GlobalLock")
    && load(GlobalUnlock, "kernel32.dll", "GlobalUnlock")
    && load(MultiByteToWideChar, "kernel32.dll", "MultiByteToWideChar")
    && load(WideCharToMultiByte, "kernel32.dll", "WideCharToMultiByte")
    && load(GetModuleHandleA, "kernel32.dll", "GetModuleHandleA")
    && load(StretchDIBits, "gdi32.dll", "StretchDIBits")
}

// UTF-8 at p to a NUL-terminated UTF-16 string in WIDE: its address.
def wide(p: long, n: long) -> long {
    let to = mem.addr(WIDE);
    let k = 0;
    if n > 0 {
        A[0] = 65001;
        A[1] = 0;
        A[2] = p;
        A[3] = n;
        A[4] = to;
        A[5] = 32000;
        k = dl.call(F[MultiByteToWideChar], &A[0], 6) & 0xffffffff;
    }
    mem.store8(to + k * 2, 0);
    mem.store8(to + k * 2 + 1, 0);
    to
}
def wide_str(s: str) -> long { wide(dl.cstr(s), min(len(s), 4000)) }

def lo16(v: long) -> long { let x = v & 0xffff; x >= 32768 ? x - 65536 : x }
def signed32(v: long) -> long { let x = v & 0xffffffff; x >= 0x80000000 ? x - 0x100000000 : x }

def dpi_scale(dpi: long) -> void {
    if dpi >= 48 && dpi <= 768 { scale = dpi * 64 / 96; }
}
def find_scale() -> void {
    if F[GetDpiForWindow] != 0 {
        dpi_scale(call(GetDpiForWindow, win) & 0xffffffff);
    } else if dc != 0 && F[GetDeviceCaps] != 0 {
        dpi_scale(call(GetDeviceCaps, dc, 88) & 0xffffffff);    // LOGPIXELSX
    }
}
def refresh_scale() -> void {
    if F[GetDpiForWindow] != 0 {
        dpi_scale(call(GetDpiForWindow, win) & 0xffffffff);
    }
}

// Detach the default input context while no text field has the focus, and
// reattach it when one does. Every IMM32 call is guarded: absence is a no-op.
def ime_enable(on: bool) -> void {
    if F[ImmAssociateContext] == 0 || !up || win == 0 { return; }
    if on {
        if ime_detached && ime_hold != 0 {
            call(ImmAssociateContext, win, ime_hold);
            ime_hold = 0;
            ime_detached = false;
        }
    } else if !ime_detached {
        if F[ImmGetContext] == 0 || F[ImmReleaseContext] == 0 { return; }
        let have = call(ImmGetContext, win);
        if have == 0 { return; }
        call(ImmReleaseContext, win, have);
        let old = call(ImmAssociateContext, win, 0);
        if old != 0 { ime_hold = old; ime_detached = true; }
    }
}

def ime_place() -> void {
    if !up || win == 0 || ime_w <= 0 { return; }
    if F[ImmGetContext] == 0 || F[ImmReleaseContext] == 0 || F[ImmSetCompositionWindow] == 0 { return; }
    let himc = call(ImmGetContext, win);
    if himc == 0 { return; }
    let at = ptr_addr(&IME[0]);
    let rx = ime_x + ime_w;
    let by = ime_y + ime_h;
    // COMPOSITIONFORM: CFS_POINT, caret-box origin in client coordinates
    mem.store32(at, 2);
    mem.store32(at + 4, ime_x);
    mem.store32(at + 8, ime_y);
    mem.store32(at + 12, ime_x);
    mem.store32(at + 16, ime_y);
    mem.store32(at + 20, rx);
    mem.store32(at + 24, by);
    call(ImmSetCompositionWindow, himc, at);
    if F[ImmSetCandidateWindow] != 0 {
        let cf = at + 32;
        // CANDIDATEFORM: CFS_CANDIDATEPOS, candidate list just below the field
        mem.store32(cf, 0);
        mem.store32(cf + 4, 0x40);
        mem.store32(cf + 8, ime_x);
        mem.store32(cf + 12, by);
        mem.store32(cf + 16, ime_x);
        mem.store32(cf + 20, ime_y);
        mem.store32(cf + 24, rx);
        mem.store32(cf + 28, by);
        call(ImmSetCandidateWindow, himc, cf);
        // Some IMEs only honor CFS_EXCLUDE: keep the list off the field itself
        mem.store32(cf + 4, 0x80);
        mem.store32(cf + 8, ime_x);
        mem.store32(cf + 12, ime_y);
        call(ImmSetCandidateWindow, himc, cf);
    }
    call(ImmReleaseContext, win, himc);
}

/** Text input happens in this device rectangle; w 0 when focus left. */
def type_at(x: long, y: long, w: long, h: long) -> void {
    if ime_told && x == ime_x && y == ime_y && w == ime_w && h == ime_h { return; }
    ime_told = true;
    ime_x = x;
    ime_y = y;
    ime_w = w;
    ime_h = h;
    if w > 0 {
        ime_enable(true);
        ime_place();
    } else {
        ime_enable(false);
    }
}

/** Open a window of w x h logical pixels. False where there is no Win32. */
def open(title: str, w: long, h: long) -> bool {
    if up || !dl.windows() || !load_all() { return false }
    win = 0;
    dc = 0;
    inst = 0;
    cls_name = 0;
    width = 0;
    height = 0;
    scale = 64;
    high = 0;
    held = 0;
    shape = 0;
    tracking = false;
    last_x = 0;
    last_y = 0;
    ime_x = 0;
    ime_y = 0;
    ime_w = 0;
    ime_h = 0;
    ime_hold = 0;
    ime_detached = false;
    ime_told = false;
    RING[0] = 0;
    seen = 0;
    // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, then per-monitor v1, then system
    let aware = false;
    if F[SetProcessDpiAwarenessContext] != 0 {
        if call(SetProcessDpiAwarenessContext, -4) & 0xffffffff != 0 { aware = true; }
    }
    if !aware && F[SetProcessDpiAwareness] != 0 {
        if call(SetProcessDpiAwareness, 2) & 0xffffffff == 0 { aware = true; }
    }
    if !aware && F[SetProcessDPIAware] != 0 { call(SetProcessDPIAware); }
    let proc = os_call("y_os_gui_wndproc", &RING[0], F[DefWindowProcW]);
    if proc == 0 { return false }
    inst = call(GetModuleHandleA);
    let name = mem.addr(WIDE) + 60000;
    let cls = "YuiWindow";
    for i in 0..len(cls) { mem.store8(name + 2 * i, cls[i] as long) }
    CLS[0] = 80 | (0x23 << 32);         // CS_OWNDC | CS_HREDRAW | CS_VREDRAW
    CLS[1] = proc;
    CLS[3] = inst;
    CLS[5] = call(LoadCursorA, 0, 32512);
    CLS[8] = name;
    if call(RegisterClassExW, ptr_addr(&CLS[0])) & 0xffff == 0 { inst = 0; return false }
    cls_name = name;
    let style = 0xcf0000;
    let text = wide_str(title);             // before A is filled: it uses A too
    A[0] = 0;
    A[1] = name;
    A[2] = text;
    A[3] = style;
    A[4] = 0x80000000;
    A[5] = 0x80000000;
    A[6] = w;
    A[7] = h;
    A[8] = 0;
    A[9] = 0;
    A[10] = inst;
    A[11] = 0;
    win = dl.call(F[CreateWindowExW], &A[0], 12);
    if win == 0 {
        if F[UnregisterClassW] != 0 { call(UnregisterClassW, name, inst); }
        cls_name = 0;
        inst = 0;
        return false;
    }
    dc = call(GetDC, win);
    if dc == 0 {
        call(DestroyWindow, win);
        win = 0;
        if F[UnregisterClassW] != 0 { call(UnregisterClassW, name, inst); }
        cls_name = 0;
        inst = 0;
        return false;
    }
    find_scale();
    // now that the monitor's DPI is known, ask for the client size that was meant
    width = w * scale / 64;
    height = h * scale / 64;
    RC[0] = 0;
    RC[1] = width | (height << 32);
    call(AdjustWindowRectEx, ptr_addr(&RC[0]), style);
    // in the middle of the screen's free part, and no larger than it
    let ow = signed32(RC[1]) - signed32(RC[0]);
    let oh = signed32(RC[1] >> 32) - signed32(RC[0] >> 32);
    if F[SetWindowPos] != 0 && F[SystemParametersInfoW] != 0 {
        A[0] = 0x30;                        // SPI_GETWORKAREA
        A[1] = 0;
        A[2] = ptr_addr(&RC[2]);
        A[3] = 0;
        if dl.call(F[SystemParametersInfoW], &A[0], 4) & 0xffffffff != 0 {
            let x = signed32(RC[2]);
            let y = signed32(RC[2] >> 32);
            let fw = signed32(RC[3]) - x;
            let fh = signed32(RC[3] >> 32) - y;
            width -= max(ow - fw, 0);
            height -= max(oh - fh, 0);
            ow = min(ow, fw);
            oh = min(oh, fh);
            A[0] = win;
            A[1] = 0;
            A[2] = x + (fw - ow) / 2;
            A[3] = y + (fh - oh) / 2;
            A[4] = ow;
            A[5] = oh;
            A[6] = 4;                       // SWP_NOZORDER
            dl.call(F[SetWindowPos], &A[0], 7);
        }
    }
    up = true;
    call(ShowWindow, win, 1);
    ev.push(ev.RESIZE, width, height, scale);
    ime_enable(false);
    true
}

/** Match the title bar to a dark or light theme (Windows 10 2004 and later). */
def set_dark(on: bool) -> void {
    if !up || F[DwmSetWindowAttribute] == 0 { return; }
    RC[2] = on ? 1 : 0;
    call(DwmSetWindowAttribute, win, 20, ptr_addr(&RC[2]), 4);
}

def mods() -> long {
    let m = 0;
    if call(GetKeyState, 16) & 0x8000 != 0 { m |= ev.SHIFT }
    if call(GetKeyState, 17) & 0x8000 != 0 { m |= ev.CTRL }
    if call(GetKeyState, 18) & 0x8000 != 0 { m |= ev.ALT }
    if call(GetKeyState, 91) & 0x8000 != 0 || call(GetKeyState, 92) & 0x8000 != 0 { m |= ev.SUPER }
    m
}

def button(b: long, down: bool, lp: long) -> void {
    last_x = lo16(lp);
    last_y = lo16(lp >> 16);
    held = down ? held | b : held & ~b;
    if down { call(SetCapture, win); } else if held == 0 { call(ReleaseCapture); }
    ev.push(ev.BUTTON, last_x, last_y, b, down ? 1 : 0);
}

def capture_changed() -> void {
    if held == 0 { return; }
    let bits = held;
    held = 0;
    if bits & ev.LEFT != 0 { ev.push(ev.BUTTON, last_x, last_y, ev.LEFT, 0); }
    if bits & ev.RIGHT != 0 { ev.push(ev.BUTTON, last_x, last_y, ev.RIGHT, 0); }
    if bits & ev.MIDDLE != 0 { ev.push(ev.BUTTON, last_x, last_y, ev.MIDDLE, 0); }
}

def leave_window() -> void {
    tracking = false;
    last_x = -1;
    last_y = -1;
    ev.push(ev.MOVE, -1, -1);
}

def dpi_changed(wp: long, e0: long, e1: long) -> void {
    dpi_scale(wp & 0xffff);
    let left = signed32(e0);
    let top = signed32(e0 >> 32);
    let right = signed32(e1);
    let bottom = signed32(e1 >> 32);
    let moved = false;
    if F[SetWindowPos] != 0 && right > left && bottom > top {
        A[0] = win;
        A[1] = 0;
        A[2] = left;
        A[3] = top;
        A[4] = right - left;
        A[5] = bottom - top;
        A[6] = 0x14;                    // SWP_NOZORDER | SWP_NOACTIVATE
        if dl.call(F[SetWindowPos], &A[0], 7) & 0xffffffff != 0 { moved = true; }
    }
    if moved && F[GetClientRect] != 0 {
        call(GetClientRect, win, ptr_addr(&RC[0]));
        let cw = signed32(RC[1]) - signed32(RC[0]);
        let ch = signed32(RC[1] >> 32) - signed32(RC[0] >> 32);
        if cw > 0 && ch > 0 {
            width = cw;
            height = ch;
        }
    }
    ev.push(ev.RESIZE, width, height, scale);
}

def wheel(delta: long, lp: long, across: bool) -> void {
    RC[0] = (lo16(lp) & 0xffffffff) | (lo16(lp >> 16) << 32);
    call(ScreenToClient, win, ptr_addr(&RC[0]));
    let step = delta * 56 * 64 / 120;       // 1/64 logical pixels
    ev.push(ev.WHEEL, signed32(RC[0]), signed32(RC[0] >> 32), across ? step : 0, across ? 0 : -step);
}

def message(msg: long, wp: long, lp: long, e0: long, e1: long) -> void {
    if msg == 0x200 {
        last_x = lo16(lp);
        last_y = lo16(lp >> 16);
        ev.push(ev.MOVE, last_x, last_y);
        if !tracking && F[TrackMouseEvent] != 0 {
            let at = ptr_addr(&TME[0]);
            mem.store32(at, 24);        // sizeof(TRACKMOUSEEVENT)
            mem.store32(at + 4, 2);     // TME_LEAVE
            mem.poke(at + 8, win);
            mem.store32(at + 16, 0);
            if call(TrackMouseEvent, at) & 0xffffffff != 0 { tracking = true; }
        }
    } else if msg == 0x2a3 { leave_window(); }
    else if msg == 0x215 { capture_changed(); }
    else if msg == 0x2e0 { dpi_changed(wp, e0, e1); }
    else if msg == 0x201 || msg == 0x202 { button(ev.LEFT, msg == 0x201, lp); }
    else if msg == 0x204 || msg == 0x205 { button(ev.RIGHT, msg == 0x204, lp); }
    else if msg == 0x207 || msg == 0x208 { button(ev.MIDDLE, msg == 0x207, lp); }
    else if msg == 0x20a { wheel(lo16(wp >> 16), lp, false); }
    else if msg == 0x20e { wheel(lo16(wp >> 16), lp, true); }
    else if msg == 0x10d || msg == 0x10f { if ime_w > 0 { ime_place(); } }
    else if msg == 0x100 || msg == 0x104 || msg == 0x101 || msg == 0x105 {
        let down = msg == 0x100 || msg == 0x104;
        ev.push(ev.KEY, wp & 255, down ? 1 : 0, mods(), down && lp & 0x40000000 != 0 ? 1 : 0);
    } else if msg == 0x102 {
        let u = wp & 0xffff;
        if u >= 0xd800 && u < 0xdc00 { high = u; return; }
        if u >= 0xdc00 && u < 0xe000 {
            if high == 0 { return; }
            u = 0x10000 + ((high - 0xd800) << 10) + (u - 0xdc00);
        }
        high = 0;
        if u >= 32 && u != 127 { ev.push(ev.TEXT, u, 0); }
    } else if msg == 5 {
        if wp == 1 { return; }
        width = lp & 0xffff;
        height = (lp >> 16) & 0xffff;
        refresh_scale();
        ev.push(ev.RESIZE, width, height, scale);
    } else if msg == 7 || msg == 8 {
        if msg == 8 {
            high = 0;
            if held != 0 {
                held = 0;
                call(ReleaseCapture);
            }
        }
        ev.push(ev.FOCUS, msg == 7 ? 1 : 0);
        if msg == 7 && ime_w > 0 {
            ime_enable(true);
            ime_place();
        }
    } else if msg == 15 { ev.push(ev.EXPOSE); }
    else if msg == 16 { ev.push(ev.CLOSE); }
    else if msg == 2 { if up { up = false; ev.push(ev.CLOSE); } }
}

def drain() -> void {
    let guard = 0;
    while seen < RING[0] && guard < 4096 {
        let wrote = RING[0];
        if wrote - seen > 256 { seen = wrote - 256 }
        let at = 8 + seen % 256 * 6;
        if RING[at] == win { message(RING[at + 1], RING[at + 2], RING[at + 3], RING[at + 4], RING[at + 5]); }
        seen++;
        guard++;
    }
}

/** Dispatch every waiting message into the event queue. */
def pump() -> void {
    if !up { return; }
    drain();
    let guard = 0;
    while guard < 1000 {
        A[0] = ptr_addr(&MSG[0]);
        A[1] = 0;
        A[2] = 0;
        A[3] = 0;
        A[4] = 1;
        if dl.call(F[PeekMessageW], &A[0], 5) & 0xffffffff == 0 { break }
        let msg = MSG[1] & 0xffffffff;
        // AltGr arrives as Ctrl+Alt: translate first so its character is not lost
        if msg == 0x100 || msg == 0x104 { call(TranslateMessage, ptr_addr(&MSG[0])); }
        call(DispatchMessageW, ptr_addr(&MSG[0]));
        drain();
        guard++;
    }
}

/** Sleep until a message arrives, at most `ms`. */
def wait(ms: long) -> void {
    if !up { return; }
    A[0] = 0;
    A[1] = 0;
    A[2] = 0;
    A[3] = ms;
    A[4] = 0x4ff;
    A[5] = 0;
    dl.call(F[MsgWait], &A[0], 6);
}

def set_title(s: str) -> void { if up { call(SetWindowTextW, win, wide_str(s)); } }

def set_cursor(i: long) -> void {
    if !up || i == shape { return; }
    shape = i;
    let id = match i { 1 => 32649, 2 => 32513, 3 => 32644, 4 => 32645, 5 => 32646, 6 => 32648, _ => 32512 };
    let c = call(LoadCursorA, 0, id);
    call(SetClassLongPtrW, win, -12, c);
    call(SetCursor, c);
}

def copy(p: long, n: long) -> void {
    if call(OpenClipboard, win) & 0xffffffff == 0 { return; }
    call(EmptyClipboard);
    let m = n < 0 ? 0 : min(n, 32000);
    if p == 0 { m = 0; }
    let h = call(GlobalAlloc, 2, (m + 1) * 2);
    if h == 0 { call(CloseClipboard); return; }
    let to = call(GlobalLock, h);
    if to == 0 {
        if F[GlobalFree] != 0 { call(GlobalFree, h); }
        call(CloseClipboard);
        return;
    }
    let k = 0;
    if m > 0 {
        A[0] = 65001;
        A[1] = 0;
        A[2] = p;
        A[3] = m;
        A[4] = to;
        A[5] = m + 1;
        k = dl.call(F[MultiByteToWideChar], &A[0], 6) & 0xffffffff;
        if k == 0 {
            call(GlobalUnlock, h);
            if F[GlobalFree] != 0 { call(GlobalFree, h); }
            call(CloseClipboard);
            return;
        }
    }
    mem.store8(to + k * 2, 0);
    mem.store8(to + k * 2 + 1, 0);
    call(GlobalUnlock, h);
    if call(SetClipboardData, 13, h) & 0xffffffff == 0 {
        if F[GlobalFree] != 0 { call(GlobalFree, h); }
    }
    call(CloseClipboard);
}

def paste() -> void {
    if call(OpenClipboard, win) & 0xffffffff == 0 { return; }
    let h = call(GetClipboardData, 13);
    if h != 0 {
        let from = call(GlobalLock, h);
        if from != 0 {
            let to = mem.addr(WIDE);
            A[0] = 65001;
            A[1] = 0;
            A[2] = from;
            A[3] = -1;
            A[4] = to;
            A[5] = 60000;
            A[6] = 0;
            A[7] = 0;
            let k = dl.call(F[WideCharToMultiByte], &A[0], 8) & 0xffffffff;
            if k > 0 {
                k--;
                ev.paste_begin();
                for i in 0..k { ev.paste_byte(mem.load8(to + i)) }
                ev.push(ev.PASTE);
            }
            call(GlobalUnlock, h);
        }
    }
    call(CloseClipboard);
}

/** True when the system asks for reduced motion (client area animations off). */
def reduced_motion() -> bool {
    if F[SystemParametersInfoW] == 0 { return false; }
    let at = ptr_addr(&HC[0]);
    mem.store32(at, 0);
    A[0] = 0x1042;                      // SPI_GETCLIENTAREAANIMATION
    A[1] = 0;
    A[2] = at;
    A[3] = 0;
    if dl.call(F[SystemParametersInfoW], &A[0], 4) & 0xffffffff == 0 { return false; }
    mem.load32(at) == 0
}

/** True when Windows high contrast is on. */
def high_contrast() -> bool {
    if F[SystemParametersInfoW] == 0 { return false; }
    let at = ptr_addr(&HC[0]);
    mem.store32(at, 16);                // sizeof(HIGHCONTRASTW) on x64
    mem.store32(at + 4, 0);
    mem.poke(at + 8, 0);
    A[0] = 0x42;                        // SPI_GETHIGHCONTRAST
    A[1] = 16;
    A[2] = at;
    A[3] = 0;
    if dl.call(F[SystemParametersInfoW], &A[0], 4) & 0xffffffff == 0 { return false; }
    mem.load32(at + 4) & 1 != 0         // HCF_HIGHCONTRASTON
}

/** Show the rectangle of a 0xXXRRGGBB buffer `stride` pixels wide. */
def present(pixels: long, stride: long, x0: long, y0: long, x1: long, y1: long) -> void {
    let w = x1 - x0;
    let h = y1 - y0;
    if !up || w <= 0 || h <= 0 { return; }
    BMI[0] = 40 | (stride << 32);
    BMI[1] = (-h & 0xffffffff) | (1 << 32) | (32 << 48);
    A[0] = dc;
    A[1] = x0;
    A[2] = y0;
    A[3] = w;
    A[4] = h;
    A[5] = x0;
    A[6] = 0;
    A[7] = w;
    A[8] = h;
    A[9] = pixels + y0 * stride * 4;
    A[10] = ptr_addr(&BMI[0]);
    A[11] = 0;
    A[12] = 0xcc0020;
    dl.call(F[StretchDIBits], &A[0], 13);
}

def lower(c: long) -> long { c >= 65 && c <= 90 ? c + 32 : c }

def starts(url: str, head: str) -> bool {
    if len(url) < len(head) { return false; }
    for i in 0..len(head) {
        if lower(url[i] as long) != lower(head[i] as long) { return false; }
    }
    true
}

def url_ok(url: str) -> bool {
    let n = len(url);
    if n < 8 || n > 4000 { return false; }
    if !starts(url, "http://") && !starts(url, "mailto:") {
        if !starts(url, "https://") || n < 9 { return false; }
    }
    for i in 0..n {
        let c = url[i] as long;
        if c < 32 || c == 127 { return false; }
    }
    true
}

/** Open an http(s) or mailto URL with the system's default handler. */
def open_url(url: str) -> void {
    if F[ShellExecuteW] == 0 || !url_ok(url) { return; }
    let text = wide_str(url);
    let op = mem.addr(WIDE) + 32768;
    let word = "open";
    for i in 0..len(word) { mem.store8(op + i * 2, word[i] as long) }
    mem.store8(op + len(word) * 2, 0);
    mem.store8(op + len(word) * 2 + 1, 0);
    A[0] = up ? win : 0;
    A[1] = op;
    A[2] = text;
    A[3] = 0;
    A[4] = 0;
    A[5] = 1;                           // SW_SHOWNORMAL
    dl.call(F[ShellExecuteW], &A[0], 6);
}

def close() -> void {
    if !up && win == 0 { return; }
    up = false;
    if held != 0 {
        held = 0;
        call(ReleaseCapture);
    }
    if ime_detached && ime_hold != 0 && F[ImmAssociateContext] != 0 {
        call(ImmAssociateContext, win, ime_hold);
    }
    ime_hold = 0;
    ime_detached = false;
    if win != 0 {
        if dc != 0 && F[ReleaseDC] != 0 { call(ReleaseDC, win, dc); }
        dc = 0;
        call(DestroyWindow, win);
        if cls_name != 0 && F[UnregisterClassW] != 0 { call(UnregisterClassW, cls_name, inst); }
        win = 0;
    }
    cls_name = 0;
    inst = 0;
    high = 0;
    tracking = false;
    shape = 0;
    width = 0;
    height = 0;
    ime_x = 0;
    ime_y = 0;
    ime_w = 0;
    ime_h = 0;
    ime_told = false;
    RING[0] = 0;
    seen = 0;
}
