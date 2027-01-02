// GLES 3 depth is sampled on the GPU. Only diagnostic color captures wait.
import std.gfx;
import std.img;
import std.window;
import std.syslib as dl;

const VERTEX = "#version 300 es\nlayout(location=0) in vec2 point; uniform vec4 u_data[1]; void main(){ gl_Position=vec4(point+u_data[0].xy,u_data[0].z,1.); }";
const INSTANCED = "#version 300 es\nlayout(location=0) in vec2 point; layout(location=1) in vec3 offset; void main(){ gl_Position=vec4(point+offset.xy,offset.z,1.); }";
const GREEN = "#version 300 es\nprecision highp float; out vec4 c; void main(){ c=vec4(0.,1.,0.,1.); }";
const SCREEN = "#version 300 es\nlayout(location=0) in vec2 point; out vec2 uv; void main(){ gl_Position=vec4(point,0.,1.); uv=point*0.5+0.5; }";
// R: raw depth. G: green from the color attachment. B: depth precision
// distinguishes 0.3125 from the closest normalized 8-bit value.
const READ = "#version 300 es\nprecision highp float; in vec2 uv; uniform highp sampler2D u_texture0; uniform sampler2D u_texture1; out vec4 c; void main(){ float z=texture(u_texture0,uv).r; c=vec4(z,texture(u_texture1,uv).g,abs(z-0.3125)<0.000001 ? 1. : 0.,1.); }";
const GLES = "libGLESv2.so.2";

def attachment(field: long) -> long {
    let query = dl.sym(GLES, "glGetFramebufferAttachmentParameteriv");
    assert query != 0;
    let value: [i32; 1] = [-1];
    dl.call4(query, 0x8d40, 0x8d00, field, ptr_addr(&value[0]));
    value[0] as long
}

def texture_setting(field: long) -> long {
    let query = dl.sym(GLES, "glGetTexParameteriv");
    assert query != 0;
    let value: [i32; 1] = [-1];
    dl.call3(query, 0x0de1, field, ptr_addr(&value[0]));
    value[0] as long
}

// Called after clear leaves the owner's FBO current. The sampler name must
// be that of the real attachment, not a copied image or another target.
def check_attachment(z: gfx.Texture) -> Result<void, gfx.Error> {
    if z.device.backend != "gles" { assert z.gles_name() is Err<gfx.Error>; return; }
    let name = try z.gles_name();
    assert attachment(0x8cd0) == 0x1702 && attachment(0x8cd1) == name;
    assert attachment(0x8216) == 24;
    let bind = dl.sym(GLES, "glBindTexture");
    let get_error = dl.sym(GLES, "glGetError");
    assert bind != 0 && get_error != 0;
    dl.call2(bind, 0x0de1, name);
    assert texture_setting(0x884c) == 0; // no comparison
    assert texture_setting(0x2801) == 0x2600 && texture_setting(0x2800) == 0x2600;
    assert texture_setting(0x2802) == 0x812f && texture_setting(0x2803) == 0x812f;
    assert (dl.call0(get_error) & 0xffffffff) == 0;
}

def exercise() -> Result<void, gfx.Error | window.Error> {
    let d = try gfx.open(require: "sample_depth");
    defer d.close();
    let out = try d.render_target(65, 33);
    defer out.close();
    assert !out.sample_depth && out.depth_view() is Err<gfx.Error>;
    if d.backend == "gles" { assert attachment(0x8cd0) == 0x8d41; } // renderbuffer
    let owner = try d.render_target(65, 33, sample_depth: true);
    defer owner.close();
    let serial = d.serial;
    let z = try owner.depth_view();
    assert z == (try owner.depth_view()) && z.depth_only && !owner.depth_only;
    assert z.name == owner.depth && z.name != owner.name && z.revision != owner.revision;
    assert z.w == 65 && z.h == 33 && z.revision > 0;
    assert d.live_targets == 2 && d.allocations == 2 && d.serial == serial;
    try check_attachment(z);
    let m = try d.mesh([-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f], [0, 1, 2, 2, 1, 3], [2]);
    defer m.close();
    let solid = try d.pipeline(VERTEX, GREEN, [2]);
    defer solid.close();
    let batch = try d.pipeline(INSTANCED, GREEN, [2, 3]);
    defer batch.close();
    let offsets = try d.instances([3]);
    defer offsets.close();
    let read = try d.pipeline(SCREEN, READ, [2], depth: false);
    defer read.close();
    let color_only = try d.pipeline(SCREEN, GREEN, [2], depth: false);
    defer color_only.close();
    let win = try window.headless(65, 33);
    defer win.close();
    let im = img.create(65, 33);
    assert z.depth_view() is Err<gfx.Error>;
    assert z.clear() is Err<gfx.Error>;
    assert z.resize(65, 33) is Err<gfx.Error>;
    assert z.upload(im) is Err<gfx.Error>;
    assert z.linear() is Err<gfx.Error> && z.linear(false) is Err<gfx.Error>;
    assert z.capture() is Err<gfx.Error>;
    assert z.copy_from(out) is Err<gfx.Error> && out.copy_from(z) is Err<gfx.Error>;
    assert z.draw(color_only, m) is Err<gfx.Error>;
    assert z.draw_instanced(batch, m, offsets) is Err<gfx.Error>;
    if let { error: e } = d.present(z, win) { assert e.code == "usage"; }
    else { assert false }
    if let { error: e } = owner.draw(read, m, textures: [z, out]) { assert e.code == "feedback"; }
    else { assert false }
    assert !d.draws && !d.readbacks && !d.uploads && !d.copies && d.serial == serial;

    let cleared = z.revision;
    try owner.draw(solid, m, [-1f, 1f, -0.375f, 0f]);
    let drawn = z.revision;
    assert drawn > cleared && drawn != owner.revision;
    try owner.draw_instanced(batch, m, offsets);
    assert z.revision == drawn;
    try offsets.update([1f, -1f, 0.5f]);
    try owner.draw_instanced(batch, m, offsets);
    assert z.revision > drawn;
    let last_depth = z.revision;
    try out.draw(read, m, textures: [z, owner]);
    assert d.draws == 3 && !d.readbacks && !d.copies && !d.uploads;
    let picture = try out.capture();
    assert picture.pixel(2, 2) == 0xff50ffff; // z = 0.3125, top left
    assert picture.pixel(62, 30) == 0xffbfff00; // z = 0.75, bottom right
    assert picture.pixel(62, 2) == 0xffff0000; // background, z = 1
    try owner.draw(color_only, m);
    try owner.linear();
    try owner.copy_from(out);
    try owner.upload(im);
    assert z.revision == last_depth && !z.filtered && owner.filtered;
    try out.draw(read, m, textures: [z, owner]);
    assert (try out.capture()).pixel(2, 2) == 0xff5000ff;

    // Copy a renderbuffer-backed depth attachment to a sampled one. The
    // sampler remains borrowed across copies in both directions.
    let shared = try d.render_target(65, 33, sample_depth: true);
    let kept = try shared.depth_view();
    try shared.copy_from(owner, depth: true);
    assert kept.revision == shared.depth_revision && kept != z;
    try out.clear();
    try out.copy_from(shared, depth: true);
    try owner.clear();
    try owner.copy_from(out, depth: true);
    assert z.revision > last_depth && z == (try owner.depth_view());
    try out.draw(read, m, textures: [z, owner]);
    assert (try out.capture()).pixel(2, 2) == 0xff5000ff;
    assert owner.copy_from(owner, depth: true) is Err<gfx.Error>;
    assert owner.copy_from(kept, depth: true) is Err<gfx.Error>;
    shared.close();
    last_depth = z.revision;

    let name = z.name;
    z.close();
    z.close();
    assert d.live_targets == 2 && !owner.closed && z.closed;
    let borrowed = try owner.depth_view();
    assert borrowed != z && borrowed.name == name && borrowed.revision == last_depth;
    assert out.draw(read, m, textures: [z, owner]) is Err<gfx.Error>;
    try owner.clear();
    assert borrowed.revision > last_depth && z.closed && z.name == 0;
    try check_attachment(borrowed);
    let before = borrowed.revision;
    try owner.resize(65, 33);
    assert owner.resize(0, 33) is Err<gfx.Error>;
    assert borrowed.revision == before && borrowed.name == name && d.allocations == 3;
    try owner.resize(19, 7);
    assert borrowed == (try owner.depth_view()) && borrowed.w == 19 && borrowed.h == 7;
    assert borrowed.name == owner.depth && borrowed.name != name && borrowed.revision > before;
    assert d.live_targets == 2 && d.allocations == 4 && owner.filtered;
    assert owner.copy_from(out, depth: true) is Err<gfx.Error>;
    try check_attachment(borrowed);
    assert owner.draw(read, m, textures: [borrowed, out]) is Err<gfx.Error>;
    try out.draw(read, m, textures: [borrowed, owner]);
    assert (try out.capture()).pixel(2, 2) == 0xffff0000;
    let other = try gfx.open();
    defer other.close();
    let foreign = try other.render_target(19, 7, sample_depth: true);
    let alien = try foreign.depth_view();
    if let { error: e } = out.draw(read, m, textures: [alien, owner]) { assert e.code == "device"; }
    else { assert false }
    other.close();
    assert alien.gles_name() is Err<gfx.Error> && foreign.depth_view() is Err<gfx.Error>;
    alien.close();
    foreign.close();
    assert other.live_targets == 0;

    try owner.draw(solid, m, [0f, 0f, -0.375f, 0f]);
    try out.draw(read, m, textures: [borrowed, owner]);
    owner.close();
    assert borrowed.closed && borrowed.gles_name() is Err<gfx.Error>;
    assert owner.depth_view() is Err<gfx.Error> && d.live_targets == 1;
    for i in 0..12 {
        let replacement = try d.render_target(19, 7, sample_depth: true);
        let next = try replacement.depth_view();
        assert out.draw(read, m, textures: [borrowed, replacement]) is Err<gfx.Error>;
        replacement.close();
        assert next.closed;
        next.close();
    }
    borrowed.close();
    assert (try out.capture()).pixel(32, 16) == 0xff50ffff;
    assert d.live_targets == 1 && d.copies == 4 && d.uploads == 1 && d.readbacks == 5;
    println(d.driver, ": sampled depth24, ", d.draws, " draws, ", d.readbacks, " explicit color captures");
}

if let { error: e } = exercise() { eprintln(e.message); exit(1); }
