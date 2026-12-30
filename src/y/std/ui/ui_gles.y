// std/ui/ui_gles.y -- the quads of ui_paint.y on the GPU of a Linux desktop: OpenGL
// ES 3 on EGL, through the system's own driver (ui_dl.y).
//
// `open` answers false when there is no driver, or only a software one: our own
// renderer beats an emulated GPU at this job.
import ui_mem as mem;
import ui_dl as dl;
import ui_paint as paint;
import ui_font as font;

export { open, open_current, driver, frame, render, resize, close, read_pixels, forget };

embed SHADER from "shader.glsl";

let F: [long; 48] = [0; 48];
const Viewport = 0;
const CreateShader = 1;
const ShaderSource = 2;
const CompileShader = 3;
const GetShaderiv = 4;
const CreateProgram = 5;
const AttachShader = 6;
const LinkProgram = 7;
const GetProgramiv = 8;
const UseProgram = 9;
const GenBuffers = 10;
const BindBuffer = 11;
const BufferData = 12;
const GenVertexArrays = 13;
const BindVertexArray = 14;
const EnableVertexAttribArray = 15;
const VertexAttribPointer = 16;
const VertexAttribIPointer = 17;
const VertexAttribDivisor = 18;
const GenTextures = 19;
const BindTexture = 20;
const ActiveTexture = 21;
const TexParameteri = 22;
const TexStorage2D = 23;
const TexSubImage2D = 24;
const PixelStorei = 25;
const GetUniformLocation = 26;
const Uniform1i = 27;
const Uniform2i = 28;
const Enable = 29;
const BlendFunc = 30;
const ClearBufferfv = 31;
const DrawArraysInstanced = 32;
const GetString = 33;
const ReadPixels = 34;
const GetError = 35;
const NAMES = "glViewport glCreateShader glShaderSource glCompileShader glGetShaderiv glCreateProgram glAttachShader glLinkProgram glGetProgramiv glUseProgram glGenBuffers glBindBuffer glBufferData glGenVertexArrays glBindVertexArray glEnableVertexAttribArray glVertexAttribPointer glVertexAttribIPointer glVertexAttribDivisor glGenTextures glBindTexture glActiveTexture glTexParameteri glTexStorage2D glTexSubImage2D glPixelStorei glGetUniformLocation glUniform1i glUniform2i glEnable glBlendFunc glClearBufferfv glDrawArraysInstanced glGetString glReadPixels glGetError";

const EGL = "libEGL.so.1";
let A: [long; 16] = [0; 16];
let I: [long; 64] = [0; 64];            // int32 attribute lists and out values
let dpy = 0;
let surface = 0;
let context = 0;
let swap = 0;
let u_size = 0;
let images = 0;
let width = 0;
let height = 0;

def gl(f: long, a = 0, b = 0, c = 0, d = 0, e = 0, g = 0) -> long {
    A[0] = a;
    A[1] = b;
    A[2] = c;
    A[3] = d;
    A[4] = e;
    A[5] = g;
    dl.call(F[f], &A[0], 6) & 0xffffffff
}

def ints(at: long) -> long { ptr_addr(&I[at]) }
def int_at(at: long, i: long, v: long) -> void { mem.store32(ints(at) + i * 4, v); }

def load_gl() -> bool {
    let get = dl.sym(EGL, "eglGetProcAddress");
    let from = 0;
    let i = 0;
    for k in 0..len(NAMES) + 1 {
        if k == len(NAMES) || NAMES[k] == ' ' {
            let name = NAMES[from:k];
            F[i] = dl.sym("libGLESv2.so.2", name);
            if F[i] == 0 && get != 0 { F[i] = dl.call1(get, dl.cstr(name)); }
            if F[i] == 0 { return false }
            i++;
            from = k + 1;
        }
    }
    true
}

let CONF: [long; 128] = [0; 128];

def conf_addr() -> long { ptr_addr(&CONF[0]) }

// The display to draw on: the X server of window `win`, or the first GPU itself
// for an off-screen picture (win 0).
def find_display(win: long) -> long {
    if win != 0 {
        let open_x = dl.sym("libX11.so.6", "XOpenDisplay");
        if open_x == 0 { return 0 }
        let x = dl.call1(open_x, 0);
        if x == 0 { return 0 }
        // Xlib's default error handler ends the process; any harmless function will do
        let handler = dl.sym("libX11.so.6", "XSetErrorHandler");
        if handler != 0 { dl.call1(handler, dl.sym("libc.so.6", "getpid")); }
        let plat = dl.sym(EGL, "eglGetPlatformDisplay");
        let plat_ext = 0;
        if plat != 0 {
            let d = dl.call3(plat, 0x31d5, x, 0);
            if d != 0 { return d }
        }
        let proc = dl.sym(EGL, "eglGetProcAddress");
        if proc != 0 {
            plat_ext = dl.call1(proc, dl.cstr("eglGetPlatformDisplayEXT"));
            if plat_ext != 0 {
                let d = dl.call3(plat_ext, 0x31d5, x, 0);
                if d != 0 { return d }
            }
        }
        if plat != 0 || plat_ext != 0 { return 0 }
        let get = dl.sym(EGL, "eglGetDisplay");
        if get == 0 { return 0 }
        return dl.call1(get, x)
    }
    let get = dl.sym(EGL, "eglGetProcAddress");
    if get == 0 { return 0 }
    let query = dl.call1(get, dl.cstr("eglQueryDevicesEXT"));
    let platform = dl.call1(get, dl.cstr("eglGetPlatformDisplayEXT"));
    if query == 0 || platform == 0 { return 0 }
    dl.call3(query, 16, conf_addr(), ints(8));
    if mem.load32(ints(8)) == 0 { return 0 }
    dl.call3(platform, 0x313f, CONF[0], 0)
}

// Pick a config, matching the window's visual, and make a context current.
def make_context(win: long, visual: long, w: long, h: long) -> bool {
    let choose = dl.sym(EGL, "eglChooseConfig");
    let attrib = dl.sym(EGL, "eglGetConfigAttrib");
    let bind = dl.sym(EGL, "eglBindAPI");
    let init = dl.sym(EGL, "eglInitialize");
    let make = dl.sym(EGL, "eglCreateContext");
    let on_window = dl.sym(EGL, "eglCreateWindowSurface");
    let off_screen = dl.sym(EGL, "eglCreatePbufferSurface");
    let current = dl.sym(EGL, "eglMakeCurrent");
    swap = dl.sym(EGL, "eglSwapBuffers");
    if choose == 0 || attrib == 0 || bind == 0 || init == 0 || make == 0 || on_window == 0 || off_screen == 0 || current == 0 || swap == 0 { return false }
    dpy = find_display(win);
    if dpy == 0 || dl.call3(init, dpy, 0, 0) & 0xffffffff == 0 { return false }
    dl.call1(bind, 0x30a0);
    // window or pbuffer surfaces, ES 3, 8 8 8 and no alpha
    let want: [long; 13] = [0x3033, 4, 0x3040, 0x40, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3021, 0, 0x3038];
    if win == 0 { want[1] = 1; }
    for i in 0..13 { int_at(0, i, want[i]) }
    A[0] = dpy;
    A[1] = ints(0);
    A[2] = conf_addr();
    A[3] = 128;
    A[4] = ints(8);
    A[5] = 0;
    dl.call(choose, &A[0], 5);
    let config = 0;
    for i in 0..mem.load32(ints(8)) {
        if config == 0 {
            dl.call4(attrib, dpy, CONF[i], 0x302e, ints(9));
            if win == 0 || mem.load32(ints(9)) == visual { config = CONF[i]; }
        }
    }
    if config == 0 { return false }
    int_at(16, 0, 0x3098);
    int_at(16, 1, 3);
    int_at(16, 2, 0x3038);
    context = dl.call4(make, dpy, config, 0, ints(16));
    if context == 0 { return false }
    if win != 0 { surface = dl.call4(on_window, dpy, config, win, 0); }
    else {
        let size: [long; 5] = [0x3057, w, 0x3056, h, 0x3038];
        for i in 0..5 { int_at(20, i, size[i]) }
        surface = dl.call3(off_screen, dpy, config, ints(20));
    }
    if surface == 0 { return false }
    dl.call4(current, dpy, surface, surface, context) & 0xffffffff != 0
}

let loud = false;
let LOG: [long; 256] = [0; 256];
// Why a shader did not compile, on stderr: only for a backend asked for by name.
def explain(s: long) -> void {
    let f = dl.sym("libGLESv2.so.2", "glGetShaderInfoLog");
    if f == 0 { return; }
    dl.call4(f, s, 2000, 0, ptr_addr(&LOG[0]));
    let p = ptr_addr(&LOG[0]);
    while mem.load8(p) != 0 { eprint(chr(mem.load8(p))); p++; }
}

def compile(stage: long, define: str) -> long {
    let s = gl(CreateShader, stage);
    let src: *long = &I[20];
    *src = dl.cstr("#version 300 es\n");
    *(src + 1) = dl.cstr(define);
    // the embedded text sits after its length word
    let body = SHADER;
    let where: *long = ptr_from(ptr_addr(&body));
    *(src + 2) = *where + 8;
    int_at(24, 0, 16);
    int_at(24, 1, len(define));
    int_at(24, 2, len(SHADER));
    gl(ShaderSource, s, 3, ptr_addr(src), ints(24));
    gl(CompileShader, s);
    gl(GetShaderiv, s, 0x8b81, ints(28));
    if mem.load32(ints(28)) != 0 { return s }
    if loud { explain(s); };
    0
}

def texture(unit: long, format: long, side: long) -> long {
    gl(GenTextures, 1, ints(30));
    let t = mem.load32(ints(30));
    gl(ActiveTexture, 0x84c0 + unit);
    gl(BindTexture, 0xde1, t);
    gl(TexParameteri, 0xde1, 0x2801, 0x2600);
    gl(TexParameteri, 0xde1, 0x2800, 0x2600);
    gl(TexParameteri, 0xde1, 0x2802, 0x812f);
    gl(TexParameteri, 0xde1, 0x2803, 0x812f);
    gl(TexStorage2D, 0xde1, 1, format, side, side);
    t
}

def attribute(i: long, count: long, kind: long, norm: long, off: long) -> void {
    gl(EnableVertexAttribArray, i);
    gl(VertexAttribPointer, i, count, kind, norm, paint.QUAD, off);
    gl(VertexAttribDivisor, i, 1);
}

def build() -> bool {
    let vs = compile(0x8b31, "#define VERTEX\n");
    let fs = compile(0x8b30, "#define FRAGMENT\n");
    if vs == 0 || fs == 0 { return false }
    let p = gl(CreateProgram);
    gl(AttachShader, p, vs);
    gl(AttachShader, p, fs);
    gl(LinkProgram, p);
    gl(GetProgramiv, p, 0x8b82, ints(28));
    if mem.load32(ints(28)) == 0 { return false }
    gl(UseProgram, p);
    u_size = gl(GetUniformLocation, p, dl.cstr("u_size"));
    gl(Uniform1i, gl(GetUniformLocation, p, dl.cstr("u_glyphs")), 0);
    gl(Uniform1i, gl(GetUniformLocation, p, dl.cstr("u_images")), 1);
    gl(GenVertexArrays, 1, ints(30));
    gl(BindVertexArray, mem.load32(ints(30)));
    gl(GenBuffers, 1, ints(30));
    gl(BindBuffer, 0x8892, mem.load32(ints(30)));
    attribute(0, 4, 0x1404, 0, 0);
    attribute(1, 4, 0x1402, 0, 16);
    attribute(2, 4, 0x1403, 0, 24);
    attribute(3, 4, 0x1401, 1, 32);
    attribute(4, 4, 0x1401, 1, 36);
    attribute(5, 4, 0x1401, 1, 40);
    attribute(6, 4, 0x1403, 0, 44);
    attribute(7, 2, 0x1403, 0, 52);
    gl(EnableVertexAttribArray, 8);
    gl(VertexAttribIPointer, 8, 2, 0x1404, paint.QUAD, 56);
    gl(VertexAttribDivisor, 8, 1);
    gl(PixelStorei, 0xcf5, 1);
    texture(0, 0x8229, font.ATLAS);
    images = 0;
    gl(Enable, 0xbe2);
    gl(BlendFunc, 1, 0x303);
    gl(GetError) == 0
}

/** Set up the GPU for X11 window `win`, or for an off-screen w x h picture when
`win` is 0. `force` accepts a software driver too. */
def open(win: long, visual: long, w: long, h: long, force: bool) -> bool {
    if !dl.ready() { return false }
    if !make_context(win, visual, w, h) || !open_current(w, h, force) { shut(); return false }
    let interval = dl.sym(EGL, "eglSwapInterval");
    if interval != 0 { dl.call2(interval, dpy, 1); }
    true
}

/** Use an already-current ES 3 context. Its window system owns swap and teardown. */
def open_current(w: long, h: long, force: bool) -> bool {
    loud = force;
    if !load_gl() { return false }
    if !force && (driver("llvmpipe") || driver("softpipe") || driver("SwiftShader")) { return false }
    if !build() { return false }
    resize(w, h);
    forget();
    true
}

/** True when the driver's name contains `s`. */
def driver(s: str) -> bool {
    dl.contains_at(dl.call1(F[GetString], 0x1f01), s)
}

def shut() -> void {
    if dpy == 0 { return; }
    let current = dl.sym(EGL, "eglMakeCurrent");
    if current != 0 { dl.call4(current, dpy, 0, 0, 0); }
    if surface != 0 { dl.call2(dl.sym(EGL, "eglDestroySurface"), dpy, surface); }
    if context != 0 { dl.call2(dl.sym(EGL, "eglDestroyContext"), dpy, context); }
    surface = 0;
    context = 0;
    dpy = 0;
}

def close() -> void { shut(); }

def resize(w: long, h: long) -> void { width = w; height = h; }

let fresh = true;
/** Restore populated atlas rows next time, even after a context change. */
def forget() -> void { fresh = true; }

// 0..255 as the bits of a float32 in 0..1
def unit32(v: long) -> long {
    if v <= 0 { return 0 }
    // v / 255 = m * 2^e with 1 <= m < 2
    let e = 0;
    while v << e < 255 { e++; }
    return ((127 - e) << 23) + ((((v << e) - 255) << 23) + 127) / 255
}

/** Draw the list over `bg` (0xRRGGBB) and show it, waiting for the display. */
def frame(bg: long) -> void {
    render(bg);
    dl.call2(swap, dpy, surface);
}

def render(bg: long) -> void {
    gl(Viewport, 0, 0, width, height);
    int_at(32, 0, unit32((bg >> 16) & 255));
    int_at(32, 1, unit32((bg >> 8) & 255));
    int_at(32, 2, unit32(bg & 255));
    int_at(32, 3, unit32(255));
    gl(ClearBufferfv, 0x1800, 0, ints(32));
    gl(Uniform2i, u_size, width, height);
    if (fresh && font.used_y1() > 0) || font.atlas_dirty() {
        let y0 = fresh ? 0 : font.dirty_y0();
        let y1 = fresh ? font.used_y1() : font.dirty_y1();
        upload(0, y0, y1, font.ATLAS, 0x1903, font.atlas_addr() + y0 * font.ATLAS);
        font.atlas_clean();
    }
    if (fresh && paint.image_used_y1() > 0) || paint.image_dirty() {
        if images == 0 { images = texture(1, 0x8058, paint.IMAGES); }
        let y0 = fresh ? 0 : paint.image_y0();
        let y1 = fresh ? paint.image_used_y1() : paint.image_y1();
        upload(1, y0, y1, paint.IMAGES, 0x1908, paint.image_addr() + y0 * paint.IMAGES * 4);
        paint.image_clean();
    }
    fresh = false;
    gl(BufferData, 0x8892, paint.count() * paint.QUAD, paint.list_addr(), 0x88e0);
    gl(DrawArraysInstanced, 5, 0, 4, paint.count());
}

def upload(unit: long, y0: long, y1: long, side: long, format: long, p: long) -> void {
    gl(ActiveTexture, 0x84c0 + unit);
    A[0] = 0xde1;
    A[1] = 0;
    A[2] = 0;
    A[3] = y0;
    A[4] = side;
    A[5] = y1 - y0;
    A[6] = format;
    A[7] = 0x1401;
    A[8] = p;
    dl.call(F[TexSubImage2D], &A[0], 9);
}

/** Read the last frame back as R G B A rows, bottom row first (for tests). */
def read_pixels(to: long) -> void {
    A[0] = 0;
    A[1] = 0;
    A[2] = width;
    A[3] = height;
    A[4] = 0x1908;
    A[5] = 0x1401;
    A[6] = to;
    dl.call(F[ReadPixels], &A[0], 7);
}
