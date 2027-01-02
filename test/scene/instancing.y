// Real raster integration. Pass --window under X11 to exercise presentation too.
import std.gfx;
import std.img;
import std.window;
import std.syslib as dl;

const VERTEX = "#version 300 es\nlayout(location=0) in vec2 point; layout(location=1) in vec3 offset; layout(location=2) in vec4 tint; out vec4 color; void main(){ gl_Position=vec4(point+offset.xy,offset.z,1.); color=tint; }";
const FRAGMENT = "#version 300 es\nprecision highp float; in vec4 color; uniform vec4 u_data[1]; uniform sampler2D u_texture0; out vec4 c; void main(){ c=color*u_data[0]*texture(u_texture0,vec2(0.5)); }";
const PLAIN = "#version 300 es\nlayout(location=0) in vec2 point; void main(){ gl_Position=vec4(point,0.,1.); }";
const SHIFT = "#version 300 es\nlayout(location=0) in vec2 point; layout(location=1) in float x; void main(){ gl_Position=vec4(point.x+x,point.y,0.,1.); }";
const BLUE = "#version 300 es\nprecision highp float; out vec4 c; void main(){ c=vec4(0.,0.,1.,1.); }";
const GLES = "libGLESv2.so.2";

// Check the actual VAO after each batch. Merely disabling the attribute
// leaves its divisor and an owning reference to the instance buffer behind.
def attribute(location: long, key: long) -> long {
    let get = dl.sym(GLES, "glGetVertexAttribiv");
    assert get != 0;
    let value: [i32; 1] = [-1];
    dl.call3(get, location, key, ptr_addr(&value[0]));
    value[0] as long
}

def binding(key: long) -> long {
    let get = dl.sym(GLES, "glGetIntegerv");
    assert get != 0;
    let value: [i32; 1] = [-1];
    dl.call2(get, key, ptr_addr(&value[0]));
    value[0] as long & 0xffffffff
}

def check_state(m: gfx.Mesh) -> void {
    if m.device.backend != "gles" { return; }
    let get_error = dl.sym(GLES, "glGetError");
    assert get_error != 0;
    assert binding(0x85b5) == m.vao; // vertex array
    assert binding(0x8894) == m.vbo; // array buffer
    assert binding(0x8895) == m.ebo; // element array buffer
    assert attribute(0, 0x8622) == 1;
    for i in 1..3 {
        assert attribute(i, 0x8622) == 0; // enabled
        assert attribute(i, 0x88fe) == 0; // divisor
        assert attribute(i, 0x889f) == 0; // untouched, not even a disabled binding
    }
    assert (dl.call0(get_error) & 0xffffffff) == 0;
}

// A same-context producer may change bindings and leave an error, on both
// the first draw and a cache hit. Never draw or leave a private VAO bound.
def failed_draw(t: gfx.Texture, p: gfx.Pipeline, m: gfx.Mesh, buf: gfx.Instances, tint: [f32], white: gfx.Texture) -> void {
    if t.device.backend != "gles" { return; }
    let bind = dl.sym(GLES, "glBindVertexArray");
    let enable = dl.sym(GLES, "glEnable");
    assert bind != 0 && enable != 0;
    dl.call1(bind, 0);
    dl.call1(enable, 0); // GL_INVALID_ENUM
    let revision = t.revision;
    let draws = t.device.draws;
    if let { error: e } = t.draw_instanced(p, m, buf, tint, [white]) {
        assert e.code == "gles" && e.message.contains("invalid enum");
    } else { assert false }
    assert t.revision == revision && t.device.draws == draws;
    check_state(m);
    dl.call1(bind, 0);
}

def exercise() -> Result<void, gfx.Error | window.Error> {
    let show = "--window" in argv();
    let w = try (show ? window.open("Instanced", 97, 49, 64) : window.headless(97, 49));
    defer w.close();
    let d = try gfx.open(w, require: "instancing");
    defer d.close();
    let t = try d.render_target(97, 49);
    defer t.close();
    let copy = try d.render_target(97, 49);
    defer copy.close();
    let white = try d.render_target(1, 1);
    defer white.close();
    try white.clear(0xffffffff);
    let points: [f32] = [-0.2, -0.4, 0.2, -0.4, -0.2, 0.4, 0.2, 0.4];
    let m = try d.mesh(points, [0, 1, 2, 2, 1, 3], [2]);
    defer m.close();
    let p = try d.pipeline(VERTEX, FRAGMENT, [2, 3, 4]);
    defer p.close();
    let plain = try d.pipeline(PLAIN, BLUE, [2], depth: false);
    defer plain.close();
    let shift = try d.pipeline(SHIFT, BLUE, [2, 1], depth: false);
    defer shift.close();
    let layout = [3, 4];
    let buf = try d.instances(layout);
    defer buf.close();
    layout[0] = 1;
    assert buf.layout == [3, 4] && buf.count == 0 && buf.capacity == 0;
    let name = buf.vbo;
    let tint: [f32] = [1, 1, 1, 1];
    let initial = t.revision;
    try t.draw_instanced(p, m, buf, tint, [white]);
    assert d.instances([]) is Err<gfx.Error>;
    assert d.instances([0]) is Err<gfx.Error>;
    assert d.instances([5]) is Err<gfx.Error>;
    let wide: [long] = [];
    for i in 0..d.max_attributes { wide += 1; }
    assert d.instances(wide) is Err<gfx.Error>;
    assert t.draw_instanced(p, m, buf) is Err<gfx.Error>;
    assert t.draw_instanced(p, m, buf, tint) is Err<gfx.Error>;
    assert t.draw_instanced(p, m, buf, tint, [t]) is Err<gfx.Error>;
    assert t.draw(p, m, tint, [white]) is Err<gfx.Error>;
    assert t.draw_instanced(plain, m, buf) is Err<gfx.Error>;
    let swapped = try d.instances([4, 3]);
    assert t.draw_instanced(p, m, swapped, tint, [white]) is Err<gfx.Error>;
    swapped.close();
    let wrong = try d.mesh([0f, 0f, 0f], [0, 0, 0], [1]);
    assert t.draw_instanced(p, wrong, buf, tint, [white]) is Err<gfx.Error>;
    wrong.close();
    assert t.revision == initial && d.draws == 0;

    let records: [f32] = [
        -0.5, 0, -0.5, 1, 0, 0, 1,
        0.5, 0, 0, 0, 1, 0, 1,
        -0.5, 0, 0.5, 0, 0, 1, 1
    ];
    try buf.update(records[:7]);
    try buf.update(records);
    records[0] = 0f;
    assert buf.update([1f]) is Err<gfx.Error>;
    assert buf.count == 3 && buf.capacity >= 3 && buf.vbo == name;
    let capacity = buf.capacity;
    failed_draw(t, p, m, buf, tint, white);
    assert !d.draws && t.revision == initial;
    try t.draw_instanced(p, m, buf, tint, [white]);
    assert d.draws == 1 && t.revision > initial;
    check_state(m);
    try copy.copy_from(t);
    if show { try d.present(t, w); }
    // Replace the stream before the first CPU capture. The queued draw and
    // GPU copy must still see the old records, including both depth layers.
    try buf.update(records[7:14]);
    assert buf.count == 1 && buf.capacity == capacity;
    try t.clear();
    failed_draw(t, p, m, buf, tint, white);
    try t.draw_instanced(p, m, buf, tint, [white]);
    check_state(m);
    try t.draw(plain, m);
    if show { try d.present(t, w); }
    assert d.presents == (show ? 2 : 0) && !d.readbacks && !d.uploads && d.draws == 3;
    let first = try copy.capture();
    assert first.pixel(24, 24) == 0xffff0000 && first.pixel(72, 24) == 0xff00ff00;
    assert first.pixel(48, 24) == 0;
    let second = try t.capture();
    assert second.pixel(24, 24) == 0 && second.pixel(72, 24) == 0xff00ff00;
    assert second.pixel(48, 24) == 0xff0000ff;
    let revision = t.revision;
    try buf.update([]);
    try t.draw_instanced(p, m, buf, tint, [white]);
    assert buf.count == 0 && buf.capacity == capacity && t.revision == revision && d.draws == 3;

    let other = try gfx.open();
    defer other.close();
    let foreign = try other.instances([3, 4]);
    try foreign.update(records);
    // Both contexts have live instanced draws, potentially with identical names.
    let twin = try other.mesh(points, [0, 1, 2, 2, 1, 3], [2]);
    let pipeline = try other.pipeline(VERTEX, FRAGMENT, [2, 3, 4]);
    let target = try other.render_target(3, 3);
    let sample = try other.render_target(1, 1);
    try target.draw_instanced(pipeline, twin, foreign, tint, [sample]);
    check_state(twin);
    if let { error: e } = t.draw_instanced(p, m, foreign, tint, [white]) { assert e.code == "device"; }
    else { assert false }
    other.close();
    assert foreign.update([]) is Err<gfx.Error>;
    foreign.close();
    assert t.draw_instanced(p, m, foreign, tint, [white]) is Err<gfx.Error>;
    try buf.update(records);
    for i in 0..6 {
        let single = try d.instances([1]);
        try single.update([-0.5f]);
        try t.clear();
        try t.draw_instanced(p, m, buf, tint, [white]);
        try t.draw_instanced(shift, m, single);
        check_state(m);
        single.close();
        assert t.draw_instanced(shift, m, single) is Err<gfx.Error>;
    }
    assert d.draws == 15 && d.readbacks == 2;
    let alias = buf;
    buf.close();
    alias.close();
    assert alias.update(records) is Err<gfx.Error>;
    assert t.draw_instanced(p, m, alias, tint, [white]) is Err<gfx.Error>;
    let last = try t.capture();
    assert last.pixel(24, 24) == 0xff0000ff && last.pixel(48, 24) == 0xffff0000;
    assert last.pixel(72, 24) == 0xff00ff00;
    // Move one stream to another mesh, then retire that mesh first with two
    // streams still live. A replacement can reuse any of its native names.
    let fresh = try d.instances([1]);
    let pair = try d.instances([1]);
    try fresh.update([0f]);
    try pair.update([-0.5f]);
    try t.draw_instanced(shift, m, fresh);
    let twin_mesh = try d.mesh(points, [0, 1, 2, 2, 1, 3], [2]);
    try t.draw_instanced(shift, twin_mesh, fresh);
    try t.draw_instanced(shift, twin_mesh, pair);
    check_state(twin_mesh);
    m.close();
    twin_mesh.close();
    assert t.draw_instanced(shift, twin_mesh, fresh) is Err<gfx.Error>;
    let right = try d.mesh([0.3f, -0.4f, 0.7f, -0.4f, 0.3f, 0.4f, 0.7f, 0.4f], [0, 1, 2, 2, 1, 3], [2]);
    try t.clear();
    try t.draw_instanced(shift, right, fresh);
    try t.draw_instanced(shift, right, pair);
    check_state(right);
    pair.close();
    let replaced = try t.capture();
    assert replaced.pixel(24, 24) == 0 && replaced.pixel(48, 24) == 0xff0000ff && replaced.pixel(72, 24) == 0xff0000ff;
    d.close();
    assert d.instances([1]) is Err<gfx.Error>;
    assert fresh.update([]) is Err<gfx.Error>;
    fresh.close();
    println(d.driver, ": ", d.draws, " indexed draws, ", d.presents, " presents, ", d.readbacks, " explicit captures");
}

if let { error: e } = exercise() { eprintln(e.message); exit(1); }
