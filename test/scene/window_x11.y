// Integration test on a private display; requires xdotool.
// xvfb-run -a ./ycc run test/scene/window_x11.y -- --private-display
// Also pass --wm on a private X server with Openbox to exercise EWMH and WM_DELETE_WINDOW.
import std.window;
import std.process;

def drive(args: [str]) -> void {
    assert process.succeeded(process.command("xdotool", args).run());
}

def read(args: [str]) -> str {
    match process.command("xdotool", args).capture([]) {
        { value: out } => { assert !out.status.code && !out.status.signal; from_bytes(out.stdout).trim() },
        _ => { assert false; "" }
    }
}

def fullscreen(w: window.Window, enabled: bool) -> void {
    w.set_fullscreen(enabled);
    w.set_fullscreen(enabled);
    let changes = 0;
    let resized = false;
    let deadline = clock_us() + 2000000;
    while clock_us() < deadline {
        if !window.frame(100) {
            if changes && resized { break }
            continue
        }
        for e in w.events {
            if e.kind == window.FULLSCREEN { changes++; assert (e.a != 0) == enabled; }
            if e.kind == window.RESIZE { resized = true; }
        }
    }
    assert changes == 1 && w.fullscreen == enabled && resized;
}

def check_x11(with_wm: bool) -> Result<void, window.Error> {
    let editor = try window.open("Editor", 260, 130, scale: 64);
    defer editor.close();
    let preview = try window.open("Preview", 80, 60, scale: 128);
    defer preview.close();
    let a = editor.native_handle() as str;
    let b = preview.native_handle() as str;
    assert a != b && !editor.is_headless() && editor.visual_id() != 0;
    assert editor.x_display() != 0 && editor.x_display() == preview.x_display();
    assert editor.scale() == 64 && preview.width() == 160;
    try editor.set_title("Revised");
    try preview.set_cursor(window.HAND);
    while window.frame(50) {}
    drive(["windowmove", b, "320", "80", "windowfocus", a]);
    drive(["search", "--name", "^Revised$"]);
    while window.frame(50) {}
    assert editor.focused && !preview.focused;
    try preview.resize(120, 90);
    drive(["key", "a", "mousemove", "--window", b, "23", "17", "click", "1", "click", "5"]);
    let typed = false;
    let pressed = false;
    let resized = false;
    let clicked = false;
    let wheel = false;
    while window.frame(50) {
        for e in editor.events {
            if e.kind == window.KEY && e.a == 65 && e.b == 1 { pressed = true; }
            if e.kind == window.TEXT && e.a == 97 { typed = true; }
            assert e.kind != window.BUTTON && e.kind != window.WHEEL;
        }
        for e in preview.events {
            if e.kind == window.RESIZE && e.a == 240 && e.b == 180 && e.c == 128 { resized = true; }
            if e.kind == window.BUTTON && e.a == 23 && e.b == 17 && e.c == window.LEFT && e.d == 1 { clicked = true; }
            if e.kind == window.WHEEL && e.d > 0 { wheel = true; }
            assert e.kind != window.KEY && e.kind != window.TEXT;
        }
    }
    assert typed && pressed && resized && clicked && wheel;
    assert editor.width() == 260 && preview.width() == 240;
    assert !editor.key_down(65) && preview.buttons == 0;
    drive(["windowfocus", b]);
    while window.frame(50) {}
    assert !editor.focused && preview.focused;
    if with_wm {
        drive(["windowquit", a]);
    } else {
        editor.request_close();
    }
    assert window.frame(500);
    assert editor.alive() && editor.close_requested && !preview.close_requested;
    editor.close();
    assert preview.alive() && editor.native_handle() == 0;
    preview.set_visible(false);
    while window.frame(50) {}
    assert preview.suspended && !preview.redraw;
    preview.set_visible(true);
    while window.frame(50) {}
    assert !preview.suspended;
    let geometry = ["getwindowgeometry", "--shell", b];
    let before = read(geometry);
    let desktop = read(["getdisplaygeometry"]);
    fullscreen(preview, true);
    assert f"{preview.width()} {preview.height()}" == desktop;
    assert preview.native_handle() as str == b && preview.scale() == 128;
    fullscreen(preview, false);
    assert read(geometry) == before && preview.width() == 240 && preview.height() == 180;
    if !with_wm {
        fullscreen(preview, true);
        try preview.resize(140, 95);
        assert f"{preview.width()} {preview.height()}" == desktop;
        fullscreen(preview, false);
        assert preview.width() == 280 && preview.height() == 190;
        // A native resize that breaks root coverage leaves bare fullscreen.
        fullscreen(preview, true);
        drive(["windowsize", b, "322", "210"]);
        while window.frame(50) {}
        assert !preview.fullscreen && preview.width() == 322 && preview.height() == 210;
        // Same geometry on both sides: no ConfigureNotify is required.
        drive(["windowmove", b, "0", "0", "windowsize", b, "100%", "100%"]);
        while window.frame(50) {}
        assert f"{preview.width()} {preview.height()}" == desktop;
        for enabled in [true, false] {
            preview.set_fullscreen(enabled);
            assert window.frame(500) && preview.fullscreen == enabled;
        }
    }
    preview.retain_display();
    let display = preview.x_display();
    preview.close();
    let next = try window.open("New", 100, 50);
    assert next.x_display() == display && next.id != preview.id;
    preview.release_display();
    drive(["windowclose", next.native_handle() as str]);
    while window.frame(50) {}
    assert !next.alive();
    let last = try window.open("Last", 100, 50);
    assert last.alive();
    last.close();
    assert !window.frame();
}

assert len(argv()) >= 2 && argv()[1] == "--private-display", "Only run on a private X server";
if let { error: e } = check_x11(len(argv()) == 3 && argv()[2] == "--wm") { eprintln(e.message); exit(1); }
println("X11 windows ok");
