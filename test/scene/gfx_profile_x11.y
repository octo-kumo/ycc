// Xvfb: every candidate must own a valid surface, but never concurrently.
import std.env;
import std.gfx;
import std.viewport;

let trials: [gfx.Device] = []
let preferred = "vulkan"
let windowed = false

def workload(probe: gfx.Probe) -> Result<void, gfx.Error> {
    let d = probe.device
    assert !trials.some(old => !old.closed)
    assert d.surface_count() == (windowed ? 1 : 0)
    trials += d
    if d.backend != preferred { fail { code: "test", message: "try the other backend" } }
    let t = try d.render_target(48, 32)
    defer t.close()
    try probe.measure(i => t.clear(0xff007700 + i))
}

def exercise() -> Result<void, gfx.Error> {
    let pin = env.get("GFX_BACKEND") ?? "auto"
    let p = new gfx.Profile("48x32", "1", workload)
    let offscreen = try viewport.headless(48, 32, profile: p)
    assert offscreen.device.vsync(offscreen.window) == none
    if let { error: e } = offscreen.device.set_vsync(offscreen.window, false) {
        assert e.code == "unsupported"
    } else { assert false }
    assert !offscreen.device.surface_count() && !offscreen.device.presents
    offscreen.close()
    windowed = true
    let choices = pin == "auto" ? ["vulkan", "gles"] : [pin]
    for backend in choices {
        preferred = backend
        trials = []
        let stage = try viewport.open("Selection", 48, 32, profile: p)
        defer stage.close()
        println(p.report)
        if pin == "auto" {
            assert trials.some(d => d.backend == "gles") && trials.some(d => d.backend == "vulkan")
            assert !trials.some(d => !d.closed) && !p.report.contains("cached")
        } else { assert !trials.length }
        assert stage.device.backend == preferred && stage.device.surface_count() == 1
        let cache = p.cache
        let applied = try stage.device.set_vsync(stage.window, false)
        assert stage.device.vsync(stage.window) == some(applied) && p.cache == cache
        try stage.output.clear(0xff007700)
        try stage.device.present(stage.output, stage.window)
        assert stage.device.presents == 1 && !stage.device.readbacks
        p.cache = ""
    }
}
if let { error: e } = exercise() { eprintln(e.code, ": ", e.message); exit(1) }
