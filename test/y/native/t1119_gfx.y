// Platform-independent request validation. GPU tests: test/scene/gfx_*.y.
import std.gfx;
import std.window;

def unexpected(probe: gfx.Probe) -> Result<void, gfx.Error> { assert false, "invalid request ran a workload"; }
let profile = new gfx.Profile("scene", "v1", unexpected, cache: "unchanged");
if let { error: e } = gfx.open(require: "invalid-feature", profile: profile) {
    assert e.code == "unsupported" && e.message.contains("invalid-feature");
} else { assert false }

if let { error: e } = gfx.open(backend: "invalid") {
    assert e.code == "backend" && e.message.contains("invalid") && e.message.contains("gles");
} else { assert false }
if let { error: e } = gfx.open(backend: "gles", require: "ray-tracing") {
    assert e.code == "unsupported" && e.message.contains("ray-tracing") && e.message.contains("gles");
} else { assert false }
if let { error: e } = gfx.open(backend: "gles", adapter: 0) {
    assert e.code == "adapter";
} else { assert false }
if let { error: e } = gfx.open(backend: "vulkan", adapter: -2) {
    assert e.code == "adapter";
} else { assert false }
if let { value: w } = window.headless(19, 11) {
    if let { error: e } = gfx.open(w, require: "present", profile: profile) {
        assert e.code == "unsupported" && e.message.contains("present");
    } else { assert false }
    w.close();
    if let { error: e } = gfx.open(w, profile: profile) { assert e.code == "closed"; }
    else { assert false }
} else { assert false }
assert profile.cache == "unchanged";
println("gfx request validation ok");
