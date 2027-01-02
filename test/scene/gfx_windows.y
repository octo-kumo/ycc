// Run under an X server, e.g. xvfb-run -a ./ycc run test/scene/gfx_windows.y
// Pass --require-toggle on a driver known to support both modes.
import std.gfx;
import std.window;
import std.img;

def exercise() -> Result<void, gfx.Error | window.Error> {
    let first = try window.open("GLES A", 49, 31, 64);
    defer first.close();
    let second = try window.open("GLES B", 75, 43, 64);
    defer second.close();
    let d = try gfx.open(first, require: "present");
    defer d.close();
    println(d.driver, " / ", d.version);
    let on = d.backend == "vulkan" || d.max_interval > 0;
    assert d.vsync(first) == some(on) && d.vsync(second) == none;
    let off = try d.set_vsync(second, false);
    println("VSync requested on/off, configured ", on, "/", off);
    if d.backend == "gles" { assert off == (d.min_interval > 0); }
    if "--require-toggle" in argv() { assert on && !off; }
    assert (try d.set_vsync(second, false)) == off;
    assert d.vsync(second) == some(off) && d.vsync(first) == some(on);
    assert d.surface_count() == 2 && !d.presents;
    let a = try d.render_target(first.width(), first.height());
    defer a.close();
    let b = try d.render_target(second.width(), second.height());
    defer b.close();
    try a.clear(0xff12af31);
    try b.clear(0xffff0022);
    for i in 0..3 {
        try d.present(a, first);
        try d.present(b, second);
    }
    assert d.surface_count() == 2 && d.presents == 6 && !d.readbacks;
    try second.resize(93, 51);
    let deadline = clock_us() + 2000000;
    while second.width() != 93 && clock_us() < deadline { window.frame(20); }
    assert second.width() == 93 && second.height() == 51;
    try b.resize(second.width(), second.height());
    try b.clear(0xff00aaff);
    try d.present(b, second);
    try d.present(a, first);
    assert d.vsync(second) == some(off) && d.vsync(first) == some(on);
    // Real presentation across fullscreen, restored size and both mode changes.
    for full in [true, false] {
        second.set_fullscreen(full);
        // The WM can report its decision and the new extent in either order.
        deadline = clock_us() + 2000000;
        while clock_us() < deadline && (window.frame(50) || second.fullscreen != full) {}
        assert second.fullscreen == full;
        try d.present(b, second);
        assert d.vsync(second) == some(off);
        assert (try d.set_vsync(second, true)) == on;
        try d.present(b, second);
        assert d.vsync(second) == some(on);
        assert (try d.set_vsync(second, false)) == off;
    }
    assert second.width() == 93 && second.height() == 51;
    // Closing the original native window does not close its device or sibling.
    first.close();
    assert d.present(a, first) is Err<gfx.Error>;
    assert d.vsync(first) == none && d.set_vsync(first, true) is Err<gfx.Error>;
    try d.present(a, second);
    assert d.surface_count() == 1 && d.presents == 13 && !d.readbacks;
    assert d.vsync(second) == some(off);
    assert (try a.capture()).pixel(48, 30) == 0xff12af31;
    assert (try b.capture()).pixel(92, 50) == 0xff00aaff;
    let third = try window.open("GLES C", 55, 55, 64);
    defer third.close();
    try d.present(b, third);
    assert d.vsync(third) == some(on) && d.vsync(second) == some(off);
    second.close();
    third.close();
    // Keep the X connection alive across the transition (plain Xvfb may
    // otherwise reset as soon as its last client disconnects).
    let reopened = try window.open("GLES reopened", 33, 27, 64);
    defer reopened.close();
    d.close();
    let next = try gfx.open(reopened);
    defer next.close();
    assert next.present(a, reopened) is Err<gfx.Error>;
    let c = try next.render_target(33, 27);
    try c.clear(0xffaa5544);
    try next.present(c, reopened);
    assert !next.readbacks;
    next.close();
    assert reopened.alive() && next.vsync(reopened) == none;
    assert next.set_vsync(reopened, false) is Err<gfx.Error>;
    println("X11: ", d.presents + next.presents, " swaps");
}

if let { error: e } = exercise() { eprintln(e.message); exit(1); }
