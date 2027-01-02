// The PE lab can expose only Microsoft's generic OpenGL 1.1. On a graphics
// runner pass --require-gl to require the full WGL path as well as validation.
import std.gfx;
import std.window;

const VERTEX = "#version 300 es\nlayout(location=0) in vec2 point; void main(){gl_Position=vec4(point,0.,1.);}";
const FRAGMENT = "#version 300 es\nprecision highp float; uniform vec4 u_data[1]; out vec4 color; void main(){color=u_data[0];}";
let probes = 0;

def workload(probe: gfx.Probe) -> Result<void, gfx.Error> {
    probes++;
    assert probe.device.surface_count() == 1;
    let t = try probe.device.render_target(8, 8);
    defer t.close();
    try probe.measure(i => t.clear(0xff102030 + i));
}

def exercise() -> Result<void, gfx.Error | window.Error> {
    if let { error: e } = gfx.open(backend: "vulkan") {
        assert e.code == "unsupported" && e.message.contains("Windows");
    } else { assert false }
    assert gfx.open(require: "present") is Err<gfx.Error>;
    let headless = try gfx.open(backend: "gles") catch e => {
        if "--require-gl" in argv() || e.code != "unsupported" || !e.message.starts_with("WGL requires OpenGL") { fail e }
        return;
    };
    defer headless.close();
    assert !headless.surface_count() && !headless.native && headless.driver.length && headless.version.length;
    if headless.software { assert gfx.open(require: "hardware") is Err<gfx.Error>; }
    let a = try headless.render_target(8, 8, sample_depth: true);
    defer a.close();
    let p = try headless.pipeline(VERTEX, FRAGMENT, [2]);
    defer p.close();
    let mesh = try headless.mesh([-1.0f, -1.0f, 3.0f, -1.0f, -1.0f, 3.0f], [0, 1, 2], [2]);
    defer mesh.close();
    assert headless.float_color && !a.float_color;
    let data = try headless.render_target(8, 8, float_color: true);
    assert data.float_color && data.linear() is Err<gfx.Error>;
    try data.draw(p, mesh, [-2f, 130000f, 0.25f, 1f]);
    data.close();
    if let { error: e } = headless.pipeline(VERTEX, "#version 300 es\ninvalid!", [2]) {
        assert e.code == "shader" && e.message.starts_with("fragment:");
    } else { assert false }
    let first = try window.open("WGL A", 64, 48, 64);
    defer first.close();
    let second = try window.open("WGL B", 80, 60, 64);
    defer second.close();
    assert headless.present(a, first) is Err<gfx.Error>;
    let profile = new gfx.Profile("wgl", "1", workload);
    let d = try gfx.open(first, require: "present", profile: profile);
    defer d.close();
    assert d.backend == "gles" && d.native == first.native_handle() && probes == 1;
    assert d.vsync(first) == some(true) && d.vsync(second) == none;
    let off = try d.set_vsync(second, false);
    assert off == (d.min_interval > 0) && d.surface_count() == 2;
    let b = try d.render_target(16, 16);
    assert d.present(a, first) is Err<gfx.Error>;
    for i in 0..2 {
        try a.draw(p, mesh, [1.0f, 0.0f, 0.0f, 1.0f]);
        try b.clear(0xff123456 + i);
        try d.present(b, first);
        try d.present(b, second);
        assert d.vsync(first) == some(true) && d.vsync(second) == some(off);
    }
    first.close();
    assert d.present(b, first) is Err<gfx.Error>;
    try d.present(b, second);
    assert d.surface_count() == 1 && d.presents == 5 && !d.readbacks && headless.draws == 3;
    d.close(); d.close();
    assert second.alive() && d.vsync(second) == none && b.clear() is Err<gfx.Error>;
    let next = try gfx.open(second, require: "present", profile: profile);
    defer next.close();
    assert probes == 1 && profile.report.contains("cached");
    try next.present(try next.render_target(16, 16), second);
    try a.clear();
}

if let { error: e } = exercise() { eprintln(e.message); exit(1); }
println("gfx WGL checks ok");
