// Windows x64 OpenGL. Each device owns an invisible drawable so the context
// outlives every presentation window. All windows use private DCs (CS_OWNDC).
import std.syslib as dl;
import { Error } from vk_api;

export { Context, open, close, current, bind, symbol, surface, release, interval, swap };

type Context = { hwnd: long, dc: long, format: long, rc: long, set_interval: long };

enum Op {
    GetLastError, GetModuleHandleA, GetProcAddress, LoadLibraryExA,
    RegisterClassExA, DefWindowProcA, CreateWindowExA, DestroyWindow, GetDC, ReleaseDC,
    ChoosePixelFormat, DescribePixelFormat, GetPixelFormat, SetPixelFormat, SwapBuffers,
    wglCreateContext, wglDeleteContext, wglGetCurrentContext, wglMakeCurrent, wglGetProcAddress
}
let api: { Op => long } = {};
let library = 0;
let instance = 0;
let atom = 0;

def error(action: str) -> Error {
    let code = dl.call0(api[Op.GetLastError]!) & 0xffffffff;
    { code: "wgl", message: f"{action}: Win32 error {code}" }
}

def load() -> Result<void, Error> {
    if atom { return; }
    let dll = "kernel32.dll";
    for op in Op.cases {
        if op == Op.RegisterClassExA { dll = "user32.dll"; }
        if op == Op.ChoosePixelFormat { dll = "gdi32.dll"; }
        if op == Op.wglCreateContext {
            dll = "opengl32.dll";
            // LOAD_LIBRARY_SEARCH_SYSTEM32: never pick up a local replacement.
            if !library { library = dl.call3(api[Op.LoadLibraryExA]!, dl.cstr(dll), 0, 0x800); }
            if !library { fail error("load opengl32.dll") }
        }
        let name = op.name();
        let p = dll == "opengl32.dll" ? dl.call2(api[Op.GetProcAddress]!, library, dl.cstr(name)) : dl.sym(dll, name);
        if !p { fail { code: "unsupported", message: f"missing {dll} entry point: {name}" } }
        api[op] = p;
    }
    instance = dl.call1(api[Op.GetModuleHandleA]!, 0);
    let cls: [long; 10] = [0; 10];
    cls[0] = 80 | (0x20 << 32); // sizeof(WNDCLASSEXA), CS_OWNDC
    cls[1] = api[Op.DefWindowProcA]!;
    cls[3] = instance;
    cls[8] = dl.cstr("YgfxOffscreen");
    atom = dl.call1(api[Op.RegisterClassExA]!, ptr_addr(&cls[0])) & 0xffff;
    if !atom { fail error("register WGL window class") }
}

// Core 1.1 exports live in opengl32.dll. Newer functions come from the
// current ICD and must not be reused with an unrelated pixel format/device.
def symbol(name: str) -> long {
    let text = dl.cstr(name);
    let p = dl.call2(api[Op.GetProcAddress]!, library, text);
    if p { return p }
    p = dl.call1(api[Op.wglGetProcAddress]!, text);
    p == -1 || p == 0xffffffff || p == 1 || p == 2 || p == 3 ? 0 : p
}

def release(hwnd: long, dc: long) -> void {
    if hwnd && dc { dl.call2(api[Op.ReleaseDC]!, hwnd, dc); }
}

// PIXELFORMATDESCRIPTOR: double-buffered, draw to window, support OpenGL.
// Depth is in our own FBOs. SetPixelFormat is permitted only once per HWND,
// even when a probe closed and we are reopening the winning device.
def pixel_format(dc: long, required: long) -> Result<long, Error> {
    let desc: [u32; 10] = [0; 10];
    desc[0] = 40 | (1 << 16);
    desc[1] = 0x25;
    desc[2] = 32 << 8; // PFD_TYPE_RGBA, 32 color bits
    let address = ptr_addr(&desc[0]);
    let current_format = dl.call1(api[Op.GetPixelFormat]!, dc) & 0xffffffff;
    let format = required || current_format;
    if !format { format = dl.call2(api[Op.ChoosePixelFormat]!, dc, address) & 0xffffffff; }
    if !format { fail error("ChoosePixelFormat") }
    if current_format && current_format != format {
        fail { code: "unsupported", message: "incompatible WGL window pixel format" }
    }
    if !(dl.call4(api[Op.DescribePixelFormat]!, dc, format, 40, address) & 0xffffffff) { fail error("DescribePixelFormat") }
    if (desc[1] & 0x25) != 0x25 || (desc[2] & 255) != 0 || ((desc[2] >> 8) & 255) < 24 {
        fail { code: "unsupported", message: "WGL requires double-buffered RGB8" }
    }
    if !current_format && !(dl.call3(api[Op.SetPixelFormat]!, dc, format, address) & 0xffffffff) { fail error("SetPixelFormat") }
    format
}

def surface(hwnd: long, format: long) -> Result<long, Error> {
    let dc = dl.call1(api[Op.GetDC]!, hwnd);
    if !dc { fail error("GetDC") }
    if let { error: e } = pixel_format(dc, format) { release(hwnd, dc); fail e }
    dc
}

def current() -> long { dl.call0(api[Op.wglGetCurrentContext]!) }

def bind(rc: long, dc: long) -> Result<void, Error> {
    if !(dl.call2(api[Op.wglMakeCurrent]!, dc, rc) & 0xffffffff) { fail error("wglMakeCurrent") }
}

def drop(rc: long) -> void {
    if current() == rc { dl.call2(api[Op.wglMakeCurrent]!, 0, 0); }
    dl.call1(api[Op.wglDeleteContext]!, rc);
}

def close(c: Context) -> void {
    if c.rc { drop(c.rc); }
    release(c.hwnd, c.dc);
    dl.call1(api[Op.DestroyWindow]!, c.hwnd);
}

def setup(c: Context) -> Result<void, Error> {
    c.dc = dl.call1(api[Op.GetDC]!, c.hwnd);
    if !c.dc { fail error("GetDC") }
    c.format = try pixel_format(c.dc, 0);
    c.rc = dl.call1(api[Op.wglCreateContext]!, c.dc);
    if !c.rc { fail error("wglCreateContext") }
    try bind(c.rc, c.dc);
    // Bootstrap with a legacy context to resolve the modern constructor.
    // Some ICDs already return a modern compatibility context. The caller
    // checks for GLSL ES 3.00 support on the final context in either case.
    let create = symbol("wglCreateContextAttribsARB");
    if create {
        let attrs: [i32; 7] = [0x2091, 4, 0x2092, 3, 0x9126, 1, 0]; // GL 4.3 core
        let modern = dl.call3(create, c.dc, 0, ptr_addr(&attrs[0]));
        if modern {
            drop(c.rc);
            c.rc = modern;
            try bind(c.rc, c.dc);
        }
    }
    c.set_interval = symbol("wglSwapIntervalEXT");
}

def open() -> Result<Context, Error> {
    try load();
    let args: [long; 12] = [0, atom, 0, 0x86000000, 0, 0, 1, 1, 0, 0, instance, 0];
    let hwnd = dl.call(api[Op.CreateWindowExA]!, &args[0], 12);
    if !hwnd { fail error("create hidden WGL window") }
    let c: Context = { hwnd, dc: 0, format: 0, rc: 0, set_interval: 0 };
    if let { error: e } = setup(c) { close(c); fail e }
    c
}

def interval(c: Context, value: long) -> Result<void, Error> {
    if c.set_interval && !(dl.call1(c.set_interval, value) & 0xffffffff) { fail error("wglSwapIntervalEXT") }
}

def swap(dc: long) -> Result<void, Error> {
    if !(dl.call1(api[Op.SwapBuffers]!, dc) & 0xffffffff) { fail error("SwapBuffers") }
}
