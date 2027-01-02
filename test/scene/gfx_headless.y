// Explicit GPU integration test. Unavailable drivers are failures, not passes.
import std.gfx;
import std.img;

const VERT = "#version 300 es\nlayout(location=0) in vec2 point; layout(location=1) in vec2 uv; out vec2 st; uniform vec4 u_data[2]; void main(){ st=uv; gl_Position=vec4(point+u_data[0].xy,u_data[0].z,1.0); }";
const SOLID = "#version 300 es\nprecision highp float; uniform vec4 u_data[2]; out vec4 c; void main(){ c=u_data[1]; }";
const SAMPLE = "#version 300 es\nprecision highp float; in vec2 st; uniform vec4 u_data[2]; uniform sampler2D u_texture0; uniform sampler2D u_texture1; out vec4 c; void main(){ c=mix(texture(u_texture0,st),texture(u_texture1,st),u_data[1].x); }";
const QUAD = "#version 300 es\nlayout(location=0) in vec2 point; layout(location=1) in vec2 uv; out vec2 st; void main(){ st=uv; gl_Position=vec4(point,0.,1.); }";
const COPY = "#version 300 es\nprecision highp float; in vec2 st; uniform sampler2D u_texture0; out vec4 c; void main(){ c=texture(u_texture0,st); }";

def diagnostics(d: gfx.Device) -> Result<void, gfx.Error> {
    if let { error: e } = d.pipeline("#version 300 es\ninvalid!", COPY, [2, 2]) {
        assert e.code == "shader" && e.message.starts_with("vertex: ") && len(e.message) > 8;
    } else { assert false }
    if let { error: e } = d.pipeline(QUAD, "#version 300 es\ninvalid!", [2, 2]) {
        assert e.code == "shader" && e.message.starts_with("fragment: ") && len(e.message) > 10;
    } else { assert false }
    let bad = "#version 300 es\nprecision highp float; in vec3 st; out vec4 c; void main(){ c=vec4(st,1.); }";
    if let { error: e } = d.pipeline(QUAD, bad, [2, 2]) {
        assert e.code == "link" && len(e.message) > 6;
    } else { assert false }
    if let { error: e } = d.pipeline(QUAD, COPY, [2, 3]) {
        assert e.code == "layout" && e.message.contains("uv");
    } else { assert false }
    assert d.pipeline(QUAD, COPY, [2]) is Err<gfx.Error>;
    assert d.pipeline(QUAD, COPY, [0, 2]) is Err<gfx.Error>;
    let sparse = "#version 300 es\nprecision highp float; in vec2 st; uniform sampler2D u_texture1; out vec4 c; void main(){ c=texture(u_texture1,st); }";
    if let { error: e } = d.pipeline(QUAD, sparse, [2, 2]) { assert e.code == "uniform"; }
    else { assert false }
    assert d.mesh([1.0f], [0, 0, 0], [2]) is Err<gfx.Error>;
    assert d.mesh([1.0f], [0, 0], [1]) is Err<gfx.Error>;
    assert d.mesh([1.0f], [0, -1, 0], [1]) is Err<gfx.Error>;
    assert d.mesh([1.0f], [0, 1, 0], [1]) is Err<gfx.Error>;
    assert d.render_target(0, 1) is Err<gfx.Error>;
    assert d.render_target(1, d.max_size + 1) is Err<gfx.Error>;
    assert !d.allocations && !d.draws && !d.readbacks;
}

def exercise() -> Result<void, gfx.Error> {
    let d = try gfx.open(require: "depth24");
    defer d.close();
    println(d.driver, " / ", d.version);
    assert d.backend in ["gles", "vulkan"] && d.max_size > 0 && d.max_textures >= 2;
    if d.backend == "vulkan" {
        if let { error: e } = gfx.open(adapter: 64) { assert e.code == "adapter"; }
        else { assert false }
    }
    try diagnostics(d);
    let a = try d.render_target(13, 5);
    defer a.close();
    let b = try d.render_target(17, 9);
    defer b.close();
    try a.clear(0x62345678);
    try b.clear(0xff103040);
    let old_name = a.name;
    if d.backend == "gles" { assert (try a.gles_name()) == old_name; }
    else { assert a.gles_name() is Err<gfx.Error>; }
    let old_revision = a.revision;
    assert d.live_targets == 2 && old_revision != b.revision;
    try a.resize(13, 5);
    assert d.allocations == 2 && a.name == old_name;
    assert a.resize(-1, 7) is Err<gfx.Error>;
    assert a.revision == old_revision;
    try a.linear();
    assert a.revision > old_revision && a.filtered;
    let before_resize = a.revision;
    assert (try a.capture()).pixel(12, 4) == 0x62345678;
    assert a.copy_from(b) is Err<gfx.Error>;
    try a.resize(17, 9);
    assert a.filtered && a.revision > before_resize && d.live_targets == 2;
    try a.linear(false);
    assert (try a.capture()).pixel(0, 0) == 0;
    assert (try b.capture()).pixel(16, 8) == 0xff103040;

    let layout = [2, 2];
    let vertices: [f32] = [
        -1.0, -1.0, 0.0, 0.0, 1.0, -1.0, 1.0, 0.0,
        -1.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0
    ];
    let quad = try d.mesh(vertices, [0, 1, 2, 2, 1, 3], layout);
    defer quad.close();
    let solid = try d.pipeline(VERT, SOLID, layout);
    defer solid.close();
    let mix = try d.pipeline(VERT, SAMPLE, layout, depth: false);
    defer mix.close();
    let padding = " ";
    for i in 0..13 { padding += padding; }
    let long_vertex = "#version 300 es\n" + padding + QUAD[16:];
    let copy = try d.pipeline(long_vertex, COPY, layout, depth: false);
    defer copy.close();
    layout[0] = 1;
    vertices[0] = 0.0f;
    let wrong = try d.mesh(vertices, [0, 1, 2], [4]);
    assert a.draw(solid, wrong) is Err<gfx.Error>;
    wrong.close();
    let near: [f32] = [-1.0, 1.0, -0.5, 0.0, 1.0, 0.0, 0.0, 1.0];
    let far: [f32] = [0.0, 0.0, 0.5, 0.0, 0.0, 1.0, 0.0, 1.0];
    assert a.draw(solid, quad) is Err<gfx.Error>;
    assert a.draw(solid, quad, near[:7]) is Err<gfx.Error>;
    assert a.draw(solid, quad, near, [b]) is Err<gfx.Error>;
    if let { error: e } = a.draw(copy, quad, textures: [a]) { assert e.code == "feedback"; }
    else { assert false }
    assert a.copy_from(a) is Err<gfx.Error>;
    assert !d.draws;
    for i in 0..2 {
        try a.clear();
        try a.draw(solid, quad, i == 0 ? near : far);
        try a.draw(solid, quad, i == 0 ? far : near);
        let pixels = try a.capture();
        assert pixels.pixel(0, 0) == 0xffff0000;
        assert pixels.pixel(7, 3) == 0xffff0000;
        assert pixels.pixel(9, 3) == 0xff00ff00;
        assert pixels.pixel(7, 5) == 0xff00ff00;
        assert pixels.pixel(16, 8) == 0xff00ff00;
    }
    near[2] = -2.0f;
    let reads = d.readbacks;
    try b.copy_from(a);
    try a.clear(0xff0000ff);
    // A distinct uploaded image and an on-device render target in one draw.
    let im = img.create(17, 9);
    im.fill(0x80556677);
    im.set_pixel(0, 0, 0xff123456);
    im.set_pixel(16, 8, 0xffabcdef);
    let photo = try d.texture(im);
    assert photo.upload(img.create(16, 9)) is Err<gfx.Error>;
    let out = try d.render_target(17, 9);
    try out.draw(mix, quad, far, [photo, b]);
    assert d.readbacks == reads && d.uploads == 1 && d.copies == 1;
    assert (try out.capture()).px == im.px;
    far[4] = 1.0f;
    try out.draw(mix, quad, far, [photo, b]);
    photo.close();
    assert out.draw(mix, quad, far, [photo, b]) is Err<gfx.Error>;
    assert (try out.capture()).pixel(0, 0) == 0xffff0000;
    // Reset the depth buffer independently and reject a triangle outside clip Z.
    try b.clear(0xff0000ff);
    try b.draw(solid, quad, near);
    assert (try b.capture()).pixel(0, 0) == 0xff0000ff;
    try b.draw(copy, quad, textures: [out]);
    out.close();
    out.close();
    assert out.capture() is Err<gfx.Error>;
    let snapshot = try b.capture();
    assert snapshot.pixel(0, 0) == 0xffff0000 && snapshot.pixel(16, 8) == 0xff00ff00;
    assert (try a.capture()).pixel(0, 0) == 0xff0000ff;

    // The center sample of an odd viewport lies at interpolated UV (0.5, 0.5).
    let varying = "#version 300 es\nprecision highp float; in vec2 st; out vec4 c; void main(){ c=vec4(st,0.,1.); }";
    let gradient = try d.pipeline(QUAD, varying, [2, 2], depth: false);
    try a.draw(gradient, quad);
    gradient.close();
    let center = (try a.capture()).pixel(8, 4);
    assert abs(((center >> 16) & 255) - 128) <= 1 && abs(((center >> 8) & 255) - 128) <= 1;
    try a.clear(0xff0000ff);
    let translucent = try d.pipeline(VERT, SOLID, [2, 2], depth: false, blend: true);
    let half: [f32] = [0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5];
    try a.draw(translucent, quad, half);
    translucent.close();
    let blended = (try a.capture()).pixel(8, 4);
    assert (blended >> 24) == 255 && abs(((blended >> 16) & 255) - 128) <= 1 && abs((blended & 255) - 128) <= 1;
    try a.clear(0xff0000ff);

    let other = try gfx.open();
    defer other.close();
    let alien = try other.render_target(17, 9);
    try alien.clear(0xffabc123);
    assert a.copy_from(alien) is Err<gfx.Error>;
    assert a.draw(copy, quad, textures: [alien]) is Err<gfx.Error>;
    assert alien.draw(copy, quad, textures: [a]) is Err<gfx.Error>;
    assert (try a.capture()).pixel(4, 4) == 0xff0000ff;
    assert (try alien.capture()).pixel(4, 4) == 0xffabc123;
    other.close();
    assert alien.gles_name() is Err<gfx.Error>;
    assert alien.clear() is Err<gfx.Error>;
    alien.close();
    for i in 0..16 {
        let temp = try d.render_target(17, 9);
        try temp.draw(copy, quad, textures: [b]);
        try a.copy_from(temp);
        temp.close();
        assert a.draw(copy, quad, textures: [temp]) is Err<gfx.Error>;
    }
    b.close();
    copy.close();
    assert a.draw(copy, quad) is Err<gfx.Error>;
    quad.close();
    assert a.draw(solid, quad, far) is Err<gfx.Error>;
    assert (try a.capture()).px == snapshot.px;
    d.close();
    assert d.render_target(1, 1) is Err<gfx.Error>;
    assert a.resize(17, 9) is Err<gfx.Error>;
    assert snapshot.pixel(0, 0) == 0xffff0000;
    println("headless: ", d.draws, " draws, ", d.copies, " GPU copies, ", d.readbacks, " explicit captures");
}

if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1); }
