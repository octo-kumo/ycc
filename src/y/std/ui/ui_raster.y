// One backend-independent GPU replay of ui_paint's retained command list.
// The window-specific UI renderers and software path use the same quads.
import std.gfx;
import std.img;
import ui_font as font;
import ui_paint as paint;

export { Compositor, create, release, render, encode };

embed SHADER from "shader.glsl";
const HEADER = "#version 300 es\n#define GFX_UI\n#define GLES_UI\n";

// One tightly packed record in the f32 stream, in shader attribute order.
type RGBA = packed { r: f32, g: f32, b: f32, a: f32 };
type Instance = packed {
    x: f32, y: f32, w: f32, h: f32,
    cx0: f32, cy0: f32, cx1: f32, cy1: f32,
    u: f32, v: f32, uw: f32, uh: f32,
    c0: RGBA, c1: RGBA, bc: RGBA,
    r0: f32, r1: f32, r2: f32, r3: f32,
    bw: f32, kind: f32, p0: f32, lo: f32, hi: f32
};

type Compositor = {
    pipeline: gfx.Pipeline, quad: gfx.Mesh, stream: gfx.Instances, data: [f32],
    glyphs: gfx.Texture, images: gfx.Texture, glyph_revision: long, image_revision: long,
    uploads: long, draws: long, closed: bool
};

def create(d: gfx.Device) -> Result<Compositor, gfx.Error> {
    let layout = [4, 4, 4, 4, 4, 4, 4, 2, 3];
    let pipeline = try d.pipeline(HEADER + "#define VERTEX\n" + SHADER, HEADER + "#define FRAGMENT\n" + SHADER,
        [2] + layout, depth: false, blend: true);
    let quad = try d.mesh([0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f], [0, 1, 2, 2, 1, 3], [2]) catch e => { pipeline.close(); fail e };
    let stream = try d.instances(layout) catch e => { quad.close(); pipeline.close(); fail e };
    let glyphs = try d.render_target(font.ATLAS / 4, font.ATLAS) catch e => {
        stream.close(); quad.close(); pipeline.close(); fail e
    };
    let images = try d.render_target(1, 1) catch e => {
        glyphs.close(); stream.close(); quad.close(); pipeline.close(); fail e
    };
    { pipeline, quad, stream, data: [], glyphs, images, glyph_revision: -1, image_revision: -1,
        uploads: 0, draws: 0, closed: false }
}

def release(r: Compositor) -> void {
    if r.closed { return; }
    r.closed = true;
    r.glyphs.close();
    r.images.close();
    r.stream.close();
    r.quad.close();
    r.pipeline.close();
    r.data = [];
}

// Each device has its own mirror. If another renderer consumed the dirty
// range or the backing texture grew, restore all occupied rows once.
def sync(r: Compositor) -> Result<void, gfx.Error> {
    if r.glyph_revision != font.atlas_revision() {
        let full = r.glyph_revision != font.atlas_synced();
        let a = full ? 0 : font.dirty_y0();
        let b = full ? font.used_y1() : font.dirty_y1();
        if b > a {
            let rows: img.Image = { w: font.ATLAS / 4, h: b - a, px: font.atlas_rows(a, b) };
            try r.glyphs.upload_at(0, a, rows);
            r.uploads++;
        }
        r.glyph_revision = font.atlas_revision();
        font.atlas_clean();
    }
    if r.image_revision != paint.image_revision() {
        let used = paint.image_used_y1();
        let full = r.image_revision != paint.image_synced();
        if used > r.images.h || (used && r.images.w != paint.IMAGES) {
            let rows = 16;
            while rows < used { rows *= 2; }
            try r.images.resize(paint.IMAGES, rows);
            r.image_revision = -1;
            full = true;
        }
        let a = full ? 0 : paint.image_y0();
        let b = full ? used : paint.image_y1();
        if b > a {
            let rows: img.Image = { w: paint.IMAGES, h: b - a, px: paint.image_rows(a, b) };
            try r.images.upload_at(0, a, rows);
            r.uploads++;
        }
        r.image_revision = paint.image_revision();
        paint.image_clean();
    }
}

// Preserve the exact f32 division result for all 12 channels per quad.
let channel: [f32; 256] = [0f; 256];
for i in 0..256 { channel[i] = i as f32 / 255f; }

def rgba(out: RGBA, c: long) -> void {
    out.r = channel[c & 255];
    out.g = channel[(c >> 8) & 255];
    out.b = channel[(c >> 16) & 255];
    out.a = channel[(c >> 24) & 255];
}

// Promote packed fields to portable shader inputs. p1 includes two full
// 16-bit arc angles; casting the combined payload to f32 would lose bits.
def encode(a: [f32], first: long, end: long) -> void {
    let stride = sizeof(Instance) / 4;
    let size = (end - first) * stride;
    while len(a) < size { a += 0f; }
    while len(a) > size { a.pop(); }
    let i = 0;
    for k in first..end {
        let q = paint.at(k);
        let out: *Instance = ptr_from(ptr_addr(&a[i]));
        out.x = q.x as f32; out.y = q.y as f32; out.w = q.w as f32; out.h = q.h as f32;
        out.cx0 = q.cx0 as f32; out.cy0 = q.cy0 as f32; out.cx1 = q.cx1 as f32; out.cy1 = q.cy1 as f32;
        out.u = q.u as f32; out.v = q.v as f32; out.uw = q.uw as f32; out.uh = q.uh as f32;
        rgba(out.c0, q.c0 as long); rgba(out.c1, q.c1 as long); rgba(out.bc, q.bc as long);
        out.r0 = q.r0 as f32; out.r1 = q.r1 as f32; out.r2 = q.r2 as f32; out.r3 = q.r3 as f32;
        out.bw = q.bw as f32; out.kind = q.kind as f32; out.p0 = q.p0 as f32;
        out.lo = (q.p1 as long & 65535) as f32;
        out.hi = ((q.p1 as long >> 16) & 65535) as f32;
        i += stride;
    }
}

def batch(r: Compositor, t: gfx.Texture, size: [f32], input: gfx.Texture, first: long, end: long) -> Result<void, gfx.Error> {
    if first == end { return; }
    encode(r.data, first, end);
    try r.stream.update(r.data);
    try t.draw_instanced(r.pipeline, r.quad, r.stream, size, [r.glyphs, r.images, input]);
    r.draws++;
}

def render(r: Compositor, t: gfx.Texture, inputs: [gfx.Texture], bg: long, w: long, h: long) -> Result<void, gfx.Error> {
    if r.closed || t.closed || t.device.closed { fail { code: "closed", message: "UI compositor, target or device closed" } }
    if r.pipeline.device != t.device { fail { code: "device", message: "foreign UI target" } }
    if t.depth_only { fail { code: "usage", message: "cannot render UI to a depth view" } }
    if t == r.glyphs || t == r.images { fail { code: "feedback", message: "cannot render UI into its atlases" } }
    for src in inputs {
        if src.closed || src.device.closed { fail { code: "closed", message: "UI texture closed" } }
        if src.device != t.device { fail { code: "device", message: "foreign UI texture" } }
        if src == t || src.name == t.name || (t.sample_depth && src.name == t.depth) {
            fail { code: "feedback", message: "cannot sample the UI target" }
        }
        if src.depth_only { fail { code: "usage", message: "expected an RGBA UI texture" } }
    }
    try sync(r);
    try t.clear(bg | 0xff000000);
    let size: [f32] = [w as f32, h as f32, t.w as f32, t.h as f32];
    // Ordinary quads can share either neighboring texture binding. Never
    // reorder overlapping elements and never borrow a texture after replay.
    let first = 0;
    let bound: gfx.Texture? = none;
    if paint.current().external {
        for i in 0..paint.count() {
            let q = paint.at(i);
            if q.kind != paint.EXTERNAL { continue }
            let src = inputs[q.p0 as long - 1];
            if let some(old) = bound {
                if old == src { continue }
                try batch(r, t, size, old, first, i);
                first = i;
            }
            bound = some(src);
        }
    }
    try batch(r, t, size, bound ?? r.glyphs, first, paint.count());
}
