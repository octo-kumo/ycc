// Host transport shared by the browser (ui_web.js) and the native AppKit host.
// Only startup differs; the event, accessibility, quad and pixel ABIs are shared.
import ui_mem as mem;
import ui_event as ev;
import ui_paint as paint;
import ui_font as font;
import std.syslib as dl;

export { open, has_gpu, pump, wait, frame, present, set_title, set_cursor, set_dark, copy, paste, close, type_at, open_url,
    semantics, reduced_motion, high_contrast };

let HERE = dl.web() || dl.macos();

embed SCRIPT from "ui_web.js";
embed SHADER from "shader.glsl";
embed METAL from "shader.metal";

let A: [long; 16] = [0; 16];
let EV: [long; 320] = [0; 320];         // 64 events of five numbers
let f_wait = 0;
let f_poll = 0;
let f_frame = 0;
let f_pixels = 0;
let f_cursor = 0;
let f_type = 0;
let f_sem = 0;
let f_reduced = 0;
let f_contrast = 0;
let gpu = false;
let shape = -1;
let typed = 0;

// the bytes of a string sit after its length word
def bytes_of(s: str) -> long { let t = s; let p: *long = ptr_from(ptr_addr(&t)); *p + 8 }

def sym(name: str) -> long {
    if !HERE { return 0 }
    let p: *byte = ptr_from(bytes_of(name));
    os_call("y_os_host_sym", p, len(name))
}
def call(h: long, n: long) -> long { if !HERE || h <= 0 { return 0 } os_call("y_os_host_call", h, &A[0], n) }

def with_text(name: str, s: str) -> long { A[0] = bytes_of(s); A[1] = len(s); call(sym(name), 2) }

/** The browser installs its host on demand. AppKit is linked into the binary. */
def open(title: str, w: long, h: long, prefer: bool) -> bool {
    if !HERE { return false }
    gpu = false;
    if !dl.macos() {
        let run = sym("web.eval");
        if run == 0 { return false }
        A[0] = bytes_of(SCRIPT);
        A[1] = len(SCRIPT);
        A[2] = ptr_addr(&EV[0]);
        A[3] = 256;
        if call(run, 4) != 2 || EV[0] & 0xffff != 0x6b6f { return false }
    }
    A[0] = bytes_of(title);
    A[1] = len(title);
    A[2] = bytes_of(SHADER);
    A[3] = len(SHADER);
    A[4] = prefer ? 1 : 0;
    let how = 0;
    if dl.macos() {
        A[5] = w;
        A[6] = h;
        A[7] = bytes_of(METAL);
        A[8] = len(METAL);
        how = call(sym("appkit.open"), 9);
    } else { how = call(sym("ui.open"), 5); }
    if how == 0 { return false }
    gpu = how == 1;
    f_wait = sym("ui.wait");
    f_poll = sym("ui.poll");
    f_frame = sym("ui.frame");
    f_pixels = sym("ui.pixels");
    f_cursor = sym("ui.cursor");
    f_type = sym("ui.type");
    f_sem = sym("ui.semantics");
    f_reduced = sym("ui.reduced");
    f_contrast = sym("ui.contrast");
    shape = -1;
    typed = 0;
    true
}
def has_gpu() -> bool { gpu }

def pump() -> void {
    let more = true;
    while more {
        A[0] = ptr_addr(&EV[0]);
        A[1] = 64;
        let n = call(f_poll, 2);
        for i in 0..n {
            let k = EV[i * 5];
            if k == ev.PASTE { take_paste(); }
            // kind 11 (assistive focus/activate) passes through like any other event
            ev.push(k, EV[i * 5 + 1], EV[i * 5 + 2], EV[i * 5 + 3], EV[i * 5 + 4]);
        }
        more = n == 64;
    }
}

def take_paste() -> void {
    ev.paste_begin();
    A[0] = ev.paste_addr();
    A[1] = ev.PASTE_MAX;
    ev.paste_took(call(sym("ui.pasted"), 2));
}

/** Park the program until input or `ms` have passed; -1 is the next frame. */
def wait(ms: long) -> void { A[0] = ms; call(f_wait, 1); }

def frame(bg: long, w: long, h: long) -> bool {
    A[0] = paint.list_addr();
    A[1] = paint.count();
    A[2] = w;
    A[3] = h;
    A[4] = bg;
    A[5] = font.atlas_addr();
    A[6] = font.dirty_y0();
    A[7] = font.dirty_y1();
    A[8] = paint.image_addr();
    A[9] = paint.image_y0();
    A[10] = paint.image_y1();
    A[11] = font.used_y1();
    A[12] = paint.image_used_y1();
    if call(f_frame, 13) < 0 { return false }
    font.atlas_clean();
    paint.image_clean();
    true
}

def present(pixels: long, w: long, h: long, x0: long, y0: long, x1: long, y1: long) -> void {
    A[0] = pixels;
    A[1] = w;
    A[2] = w;
    A[3] = h;
    A[4] = x0;
    A[5] = y0;
    A[6] = x1;
    A[7] = y1;
    call(f_pixels, 8);
}

def set_title(s: str) -> void { with_text("ui.title", s); }
def set_cursor(i: long) -> void { if i != shape { shape = i; A[0] = i; call(f_cursor, 1); } }
def set_dark(on: bool) -> void { A[0] = on ? 1 : 0; call(sym("ui.dark"), 1); }
def type_at(x: long, y: long, w: long, h: long) -> void {
    let now = x ^ (y << 16) ^ (w << 32) ^ (h << 48);
    if now == typed { return; }
    typed = now;
    A[0] = x;
    A[1] = y;
    A[2] = w;
    A[3] = h;
    call(f_type, 4);
}
def copy(p: long, n: long) -> void { A[0] = p; A[1] = n; call(sym("ui.copy"), 2); }
def paste() -> void { call(sym("ui.paste"), 0); }
def open_url(url: str) -> void { with_text("ui.link", url); }
def close() -> void { call(sym("ui.close"), 0); shape = -1; typed = 0; }

def semantics(nodes: long, count: long, rects: long) -> void {
    A[0] = nodes;
    A[1] = count;
    A[2] = rects;
    call(f_sem, 3);
}

def reduced_motion() -> bool { call(f_reduced, 0) != 0 }
def high_contrast() -> bool { call(f_contrast, 0) != 0 }
