// Optional data attachments. Check the API, native storage and pass ordering,
// not rendered pixels. Use --require-float on runners known to support RGBA32F.
import std.gfx;
import std.img;
import std.syslib as dl;
import std.window;

const VERTEX = "#version 300 es\nlayout(location=0) in vec2 p; void main(){ gl_Position=vec4(p,0.,1.); }";
const WRITE = "#version 300 es\nprecision highp float; out vec4 c; void main(){ c=vec4(-3.25,1.125,131072.,1.0000002); }";
const READ = "#version 300 es\nprecision highp float; uniform highp sampler2D u_texture0; uniform highp sampler2D u_texture1; out vec4 c; void main(){ vec2 uv=gl_FragCoord.xy/vec2(textureSize(u_texture0,0)); vec4 data=texture(u_texture0,uv); c=vec4(data.rgb*vec3(-0.25,0.5,0.000005),texture(u_texture1,uv).r); }";

// clear() leaves the FBO bound. Verify the actual color format, even after resize.
def check_storage(t: gfx.Texture) -> void {
    assert t.float_color && !t.filtered && !t.depth_only;
    if target.os == "linux" && t.device.backend == "gles" {
        let query = dl.sym("libGLESv2.so.2", "glGetFramebufferAttachmentParameteriv");
        assert query != 0;
        let value: [i32; 1] = [0];
        for field in 0x8211..0x8216 { // component type, red through alpha sizes
            dl.call4(query, 0x8d40, 0x8ce0, field, ptr_addr(&value[0]));
            assert value[0] as long == (field == 0x8211 ? 0x1406 : 32); // GL_FLOAT
        }
    }
}

def rejected(result: Result<void, gfx.Error>, code = "usage") -> void {
    if let { error: e } = result { assert e.code == code; }
    else { assert false }
}

def exercise() -> Result<void, gfx.Error | window.Error> {
    let d = try gfx.open();
    defer d.close();
    println(d.backend, " ", d.driver, " / ", d.version, ": RGBA32F ", d.float_color);
    let out = try d.render_target(11, 7);
    defer out.close();
    assert !out.float_color && !out.filtered;
    if !d.float_color {
        assert !("--require-float" in argv());
        if let { error: e } = d.render_target(11, 7, float_color: true) { assert e.code == "unsupported"; }
        else { assert false }
        assert d.allocations == 1 && d.live_targets == 1 && d.serial == out.revision;
        try out.clear();
        return;
    }
    assert !("--expect-unsupported" in argv());
    let t = try d.render_target(1, 1, sample_depth: true, float_color: true);
    defer t.close();
    let z = try t.depth_view();
    check_storage(t);
    let first = z.revision;
    try t.clear(0xff204080);
    assert z.revision > first && z.revision == t.depth_revision;
    let before = t.revision;
    try t.resize(1, 1);
    assert t.resize(0, 1) is Err<gfx.Error> && t.revision == before;
    try t.resize(11, 7);
    check_storage(t);
    assert t.revision > before && z.revision > before && z == (try t.depth_view());
    assert z.depth_only && z.float_color && z.name == t.depth && z.w == 11 && z.h == 7;
    let other = try d.render_target(11, 7, float_color: true);
    defer other.close();
    check_storage(other);
    assert !other.sample_depth && other.depth_view() is Err<gfx.Error>;
    let m = try d.mesh([-1f, -1f, 3f, -1f, -1f, 3f], [0, 1, 2], [2]);
    defer m.close();
    let write = try d.pipeline(VERTEX, WRITE, [2]);
    defer write.close();
    let read = try d.pipeline(VERTEX, READ, [2], depth: false);
    defer read.close();
    let blend = try d.pipeline(VERTEX, WRITE, [2], blend: true);
    defer blend.close();
    let win = try window.headless(11, 7);
    defer win.close();
    let serial = d.serial;
    try t.linear(false);
    rejected(t.linear());
    rejected(t.upload(img.create(11, 7)));
    rejected(t.upload_at(0, 0, img.create(1, 1)));
    if let { error: e } = t.capture() { assert e.code == "usage"; } else { assert false }
    rejected(out.copy_from(t));
    rejected(t.copy_from(out));
    rejected(t.copy_from(other, depth: true));
    rejected(d.present(t, win));
    rejected(t.draw(blend, m));
    rejected(t.draw(read, m, textures: [t, z]), "feedback");
    rejected(t.draw(read, m, textures: [out, z]), "feedback");
    assert !t.filtered && d.serial == serial && !d.draws && !d.presents && !d.copies && !d.uploads && !d.readbacks;

    // Reuse a pipeline across formats, including both clear and load passes.
    try out.draw(write, m);
    try t.draw(write, m);
    assert z.revision > serial && t.revision > z.revision;
    try other.draw(read, m, textures: [t, z]);
    try out.draw(read, m, textures: [other, z]);
    try t.clear();
    try t.draw(write, m);
    try out.draw(read, m, textures: [t, z]);
    assert d.draws == 6 && d.allocations == 4 && d.live_targets == 3 && !d.readbacks;
    t.close();
    other.close();
    assert z.closed && !z.name && d.live_targets == 1;
    let _ = try out.capture(); // force execution of all pending passes after retirement
}

if let { error: e } = exercise() { eprintln(e.message); exit(1); }
