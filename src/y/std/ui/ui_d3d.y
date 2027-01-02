// std/ui/ui_d3d.y -- the quads of ui_paint.y on Direct3D 11 (Windows), called through COM
// vtables. The shader is shader.glsl, made HLSL by shader.hlsl and compiled by the
// d3dcompiler every Windows since 8.1 has.
//
// `open` answers false when there is no GPU, or only Windows' software one: our own
// renderer beats an emulated GPU at this job.
import ui_mem as mem;
import std.syslib as dl;
import ui_paint as paint;
import ui_font as font;

export { open, frame, resize, close, software };

let HERE = dl.windows();

embed BODY from "shader.glsl";
embed AROUND from "shader.hlsl";

let A: [long; 16] = [0; 16];
let D: [long; 48] = [0; 48];            // descriptions, zeroed by each user
let OUT: [long; 4] = [0; 4];
let device = 0;
let context = 0;
let chain = 0;
let target_view = 0;
let constants = 0;
let quads = 0;
let quads_room = 0;
let TEX: [long; 2] = [0; 2];
let VIEW: [long; 2] = [0; 2];
let layout = 0;
let vertex = 0;
let pixel = 0;
let blend = 0;
let width = 0;
let height = 0;
let soft = false;
let fresh = true;

// Method `slot` of COM object `o`, with more arguments.
def com(o: long, slot: long, n = 0, a = 0, b = 0, c = 0, d = 0, e = 0, f = 0) -> long {
    A[0] = o;
    A[1] = a;
    A[2] = b;
    A[3] = c;
    A[4] = d;
    A[5] = e;
    A[6] = f;
    dl.call(mem.peek(mem.peek(o) + slot * 8), &A[0], n + 1) & 0xffffffff
}
def failed(hr: long) -> bool { hr & 0x80000000 != 0 }
def release(o: long) -> void { if o != 0 { com(o, 2); } }
def out() -> long { OUT[0] = 0; ptr_addr(&OUT[0]) }

let at = 0;
def blank() -> long { for i in 0..48 { D[i] = 0 } ptr_addr(&D[0]) }
def put(offset: long, v: long) -> void { mem.store32(ptr_addr(&D[0]) + offset, v); }

def make_device(hwnd: long, kind: long, effect: long) -> bool {
    let create = dl.sym("d3d11.dll", "D3D11CreateDeviceAndSwapChain");
    if create == 0 { return false }
    let desc = blank();
    put(16, 28);                        // R G B A bytes
    put(28, 1);                         // one sample
    put(36, 32);                        // a render target
    put(40, 2);
    mem.poke(desc + 48, hwnd);
    put(56, 1);
    put(60, effect);
    for i in 0..3 { OUT[i] = 0 }
    A[0] = 0;
    A[1] = kind;
    A[2] = 0;
    A[3] = 0;
    A[4] = 0;
    A[5] = 0;
    A[6] = 7;
    A[7] = desc;
    A[8] = ptr_addr(&OUT[0]);
    A[9] = ptr_addr(&OUT[1]);
    A[10] = 0;
    A[11] = ptr_addr(&OUT[2]);
    if failed(dl.call(create, &A[0], 12) & 0xffffffff) { return false }
    chain = OUT[0];
    device = OUT[1];
    context = OUT[2];
    true
}

// Windows offers a software "GPU" where there is none: Microsoft's, device 0x8c.
def is_software() -> bool {
    let id = blank();
    // IID_IDXGIFactory
    put(0, 0x7b7166ec);
    put(4, 0x44ae21c7);
    put(8, 0xaec91ab2);
    put(12, 0x69e31a32);
    if failed(com(chain, 6, 2, id, out())) { return false }
    let factory = OUT[0];
    let yes = false;
    if !failed(com(factory, 7, 2, 0, out())) {
        let adapter = OUT[0];
        let d = blank();
        if !failed(com(adapter, 8, 1, d)) { yes = mem.load32(d + 256) == 0x1414 && mem.load32(d + 260) == 0x8c; }
        release(adapter);
    }
    release(factory);
    yes
}

let TEXT: [byte] = [];
if HERE { TEXT = mem.zeros(32768); }
let wrote = 0;
def write(s: str, from: long, to: long) -> void { for i in from..to { TEXT[wrote] = s[i]; wrote++; } }

// Compile one stage: a blob, or 0.
def compile(define: str, entry: str, model: str, loud: bool) -> long {
    let f = dl.sym("d3dcompiler_47.dll", "D3DCompile");
    if f == 0 { return 0 }
    let mark = 0;
    while AROUND[mark] != '@' || AROUND[mark + 1] != '@' { mark++; }
    let rest = mark;
    while AROUND[rest] == '@' { rest++; }
    wrote = 0;
    write(define, 0, len(define));
    write(AROUND, 0, mark);
    write(BODY, 0, len(BODY));
    write(AROUND, rest, len(AROUND));
    OUT[0] = 0;
    OUT[1] = 0;
    A[0] = mem.addr(TEXT);
    A[1] = wrote;
    A[2] = 0;
    A[3] = 0;
    A[4] = 0;
    A[5] = dl.cstr(entry);
    A[6] = dl.cstr(model);
    A[7] = 1 << 15;                     // optimise fully
    A[8] = 0;
    A[9] = ptr_addr(&OUT[0]);
    A[10] = ptr_addr(&OUT[1]);
    let hr = dl.call(f, &A[0], 11) & 0xffffffff;
    let blob = OUT[0];
    let log = OUT[1];
    if log != 0 {
        if loud && failed(hr) {
            let p = blob_at(log);
            while mem.load8(p) != 0 { eprint(chr(mem.load8(p))); p++; }
        }
        release(log);
    }
    failed(hr) ? 0 : blob
}
def blob_at(b: long) -> long { A[0] = b; dl.call(mem.peek(mem.peek(b) + 24), &A[0], 1) }
def blob_size(b: long) -> long { A[0] = b; dl.call(mem.peek(mem.peek(b) + 32), &A[0], 1) }

def make_texture(i: long, side: long, format: long) -> bool {
    let d = blank();
    put(0, side);
    put(4, side);
    put(8, 1);
    put(12, 1);
    put(16, format);
    put(20, 1);
    put(32, 8);                         // read by shaders
    if failed(com(device, 5, 3, d, 0, out())) { return false }
    TEX[i] = OUT[0];
    if failed(com(device, 7, 3, TEX[i], 0, out())) { return false }
    VIEW[i] = OUT[0];
    true
}

def make_buffer(size: long, bind: long) -> long {
    let d = blank();
    put(0, size);
    put(4, 2);                          // written by us every frame
    put(8, bind);
    put(12, 0x10000);
    failed(com(device, 3, 3, d, 0, out())) ? 0 : OUT[0]
}

def make_pipeline(loud: bool) -> bool {
    let vs = compile("#define VERTEX\n", "vertex", "vs_4_0", loud);
    let ps = compile("#define FRAGMENT\n", "pixel", "ps_4_0", loud);
    if vs == 0 || ps == 0 { return false }
    if failed(com(device, 12, 4, blob_at(vs), blob_size(vs), 0, out())) { return false }
    vertex = OUT[0];
    if failed(com(device, 15, 4, blob_at(ps), blob_size(ps), 0, out())) { return false }
    pixel = OUT[0];
    // the 64 bytes of a Quad: format, offset
    let shape = [4, 0, 14, 16, 12, 24, 28, 32, 28, 36, 28, 40, 12, 44, 36, 52, 18, 56];
    let d = blank();
    let name = dl.cstr("A");
    for i in 0..9 {
        mem.poke(d + i * 32, name);
        put(i * 32 + 8, i);
        put(i * 32 + 12, shape[i * 2]);
        put(i * 32 + 20, shape[i * 2 + 1]);
        put(i * 32 + 24, 1);            // one per quad
        put(i * 32 + 28, 1);
    }
    if failed(com(device, 11, 5, d, 9, blob_at(vs), blob_size(vs), out())) { return false }
    layout = OUT[0];
    release(vs);
    release(ps);
    d = blank();
    // premultiplied: ONE, INV_SRC_ALPHA, ADD
    put(8, 1);
    put(12, 2);
    put(16, 6);
    put(20, 1);
    put(24, 2);
    put(28, 6);
    put(32, 1);
    put(36, 15);
    if failed(com(device, 20, 2, d, out())) { return false }
    blend = OUT[0];
    constants = make_buffer(16, 4);
    constants != 0 && make_texture(0, font.ATLAS, 61)
}

/** Set up the GPU for a window. `force` accepts Windows' software one too. */
def open(hwnd: long, force: bool) -> bool {
    if !HERE { return false }
    if !make_device(hwnd, 1, 4) && !make_device(hwnd, 1, 0) && !(force && make_device(hwnd, 5, 0)) { return false }
    soft = is_software();
    if (soft && !force) || !make_pipeline(force) { close(); return false }
    fresh = true;
    true
}
/** True when the "GPU" is Windows' software one. */
def software() -> bool { soft }

def resize(w: long, h: long) -> void {
    if !HERE || chain == 0 { return; }
    if w == width && h == height && target_view != 0 { return; }
    width = w;
    height = h;
    com(context, 33, 3, 0, 0, 0);
    release(target_view);
    target_view = 0;
    com(chain, 13, 5, 0, w, h, 0, 0);
    let id = blank();
    // IID_ID3D11Texture2D
    put(0, 0x6f15aaf2);
    put(4, 0x4e89d208);
    put(8, 0x9548b49a);
    put(12, 0x9c4fd335);
    if failed(com(chain, 9, 3, 0, id, out())) { return; }
    let buffer = OUT[0];
    if !failed(com(device, 9, 3, buffer, 0, out())) { target_view = OUT[0]; }
    release(buffer);
}

// Replace what a dynamic buffer holds.
def fill(buffer: long, from: long, n: long) -> void {
    OUT[0] = 0;
    if failed(com(context, 14, 5, buffer, 0, 4, 0, ptr_addr(&OUT[0]))) { return; }
    let to: *long = ptr_from(OUT[0]);
    let q: *long = ptr_from(from);
    let k = n / 8;
    while k > 0 { *to = *q; to += 1; q += 1; k--; }
    com(context, 15, 2, buffer, 0);
}

def upload(i: long, y0: long, y1: long, row: long, from: long) -> void {
    let box = blank();
    put(4, y0);
    put(12, i == 0 ? font.ATLAS : paint.IMAGES);
    put(16, y1);
    put(20, 1);
    com(context, 48, 6, TEX[i], 0, box, from + y0 * row, row, 0);
}

// 0..255 as the bits of a float32 in 0..1
def unit32(v: long) -> long {
    if v <= 0 { return 0 }
    let e = 0;
    while v << e < 255 { e++; }
    return ((127 - e) << 23) + ((((v << e) - 255) << 23) + 127) / 255
}
// A whole number as the bits of a float32.
def float32(v: long) -> long {
    if v <= 0 { return 0 }
    let e = 0;
    while v >> (e + 1) != 0 { e++; }
    return ((127 + e) << 23) | ((v << (23 - e)) & 0x7fffff)
}

/** Draw the list over `bg` (0xRRGGBB) and show it, waiting for the display. False when
the GPU went away. */
def frame(bg: long) -> bool {
    if !HERE || target_view == 0 { return false }
    let n = paint.count();
    if n > quads_room || quads == 0 {
        release(quads);
        quads_room = max(n * 2, 4096);
        quads = make_buffer(quads_room * paint.QUAD, 1);
        if quads == 0 { quads_room = 0; return false }
    }
    if (fresh && font.used_y1() > 0) || font.atlas_dirty() {
        upload(0, fresh ? 0 : font.dirty_y0(), fresh ? font.used_y1() : font.dirty_y1(), font.ATLAS, font.atlas_addr());
        font.atlas_clean();
    }
    if (fresh && paint.image_used_y1() > 0) || paint.image_dirty() {
        if TEX[1] == 0 && !make_texture(1, paint.IMAGES, 28) { return false }
        upload(1, fresh ? 0 : paint.image_y0(), fresh ? paint.image_used_y1() : paint.image_y1(), paint.IMAGES * 4, paint.image_addr());
        paint.image_clean();
    }
    fresh = false;
    fill(quads, paint.list_addr(), n * paint.QUAD);
    let d = blank();
    put(0, width);
    put(4, height);
    fill(constants, d, 16);
    OUT[1] = target_view;
    com(context, 33, 3, 1, ptr_addr(&OUT[1]), 0);
    d = blank();
    put(0, unit32((bg >> 16) & 255));
    put(4, unit32((bg >> 8) & 255));
    put(8, unit32(bg & 255));
    put(12, unit32(255));
    com(context, 50, 2, target_view, d);
    d = blank();
    put(8, float32(width));
    put(12, float32(height));
    put(20, float32(1));
    com(context, 44, 2, 1, d);
    com(context, 17, 1, layout);
    com(context, 24, 1, 5);
    d = blank();
    mem.poke(d, quads);
    put(8, paint.QUAD);
    put(16, 0);
    com(context, 18, 5, 0, 1, d, d + 8, d + 16);
    com(context, 11, 3, vertex, 0, 0);
    com(context, 9, 3, pixel, 0, 0);
    OUT[1] = constants;
    com(context, 7, 3, 0, 1, ptr_addr(&OUT[1]));
    com(context, 16, 3, 0, 1, ptr_addr(&OUT[1]));
    com(context, 8, 3, 0, 2, ptr_addr(&VIEW[0]));
    com(context, 35, 3, blend, 0, 0xffffffff);
    com(context, 21, 4, 4, n, 0, 0);
    !failed(com(chain, 8, 2, 1, 0))
}

def close() -> void {
    if !HERE { return; }
    release(target_view);
    release(quads);
    release(constants);
    for i in 0..2 { release(VIEW[i]); release(TEX[i]); VIEW[i] = 0; TEX[i] = 0; }
    release(layout);
    release(vertex);
    release(pixel);
    release(blend);
    release(chain);
    release(context);
    release(device);
    target_view = 0;
    quads = 0;
    quads_room = 0;
    constants = 0;
    layout = 0;
    vertex = 0;
    pixel = 0;
    blend = 0;
    chain = 0;
    context = 0;
    device = 0;
}
