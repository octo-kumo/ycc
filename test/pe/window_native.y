// Deliver messages to real HWNDs on this thread only; no desktop automation.
import std.window;
import std.syslib as dl;

def api(name: str) -> long {
    let fn = dl.sym("user32.dll", name);
    assert fn != 0;
    fn
}
let post_message = api("PostMessageW");
def post(w: window.Window, msg: long, wp = 0, lp = 0) -> void {
    assert dl.call4(post_message, w.native_handle(), msg, wp, lp) & 0xffffffff;
}

def exercise() -> Result<void, window.Error> {
    let a = try window.open("Editor", 320, 240, 64);
    defer a.close();
    let b = try window.open("Preview", 120, 80, 128);
    defer b.close();
    let hwnd = a.native_handle();
    assert hwnd && b.native_handle() && hwnd != b.native_handle();
    assert a.x_display() == 0 && a.visual_id() == 0 && !a.is_headless();
    assert !a.send(window.CLOSE) && !a.close_requested;
    assert dl.call2(api("GetClassLongW"), hwnd, -26) & 0x20; // CS_OWNDC
    assert a.width() == 320 && b.width() == 240 && b.height() == 160;
    try a.set_title("Revised 窓");
    let text: [long; 4] = [0; 4];
    assert dl.call3(api("GetWindowTextW"), hwnd, ptr_addr(&text[0]), 16) == 9;
    assert text[2] == 0x7a93;
    try a.set_cursor(window.HAND);
    try b.set_cursor(window.CROSSHAIR);
    assert a.cursor != b.cursor && b.set_cursor(999) is Err<window.Error>;
    a.set_visible(true);
    dl.call1(api("SetFocus"), hwnd);
    assert window.frame(500);
    assert a.focused && !b.focused;

    try b.resize(151, 100);
    post(a, 0x100, 17, 1); // Ctrl-down, left press and drag beyond client bounds
    post(a, 0x201, 9, 7 | (11 << 16));
    post(a, 0x200, 9, 0xfff6 | (23 << 16));
    post(a, 0x102, 65); // separate this move from subsequent OS-generated motion
    post(b, 0x102, 0xd83d);
    post(b, 0x102, 0xde80);
    assert window.frame(500);
    assert a.key_down(17) && a.mods == window.CTRL && a.buttons == window.LEFT;
    assert dl.call0(api("GetCapture")) == hwnd;
    let ctrl = false;
    let pressed = false;
    let dragged = false;
    for e in a.events {
        if e.kind == window.KEY && e.a == 17 { ctrl = e.b == 1 && e.c == window.CTRL && !e.d; }
        if e.kind == window.BUTTON { pressed = ctrl && e.a == 7 && e.b == 11 && e.c == window.LEFT && e.d == 1; }
        if e.kind == window.MOVE && e.a == -10 && e.b == 23 { dragged = pressed; }
    }
    assert dragged;
    let resized = false;
    let committed = false;
    for e in b.events {
        assert e.kind != window.BUTTON && e.kind != window.KEY;
        if e.kind == window.RESIZE { resized = e.a == 302 && e.b == 200 && e.c == 128; }
        if e.kind == window.TEXT { committed = e.a == 0x1f680; }
    }
    assert resized && committed;

    post(a, 0x202, 8);
    post(a, 0x101, 17, 0xc0000001);
    post(a, 0x207, 16);
    post(a, 0x200, 16, 35 | (47 << 16));
    post(a, 0x208, 0, 35 | (47 << 16));
    let point = 13 | (17 << 32);
    assert dl.call2(api("ClientToScreen"), hwnd, ptr_addr(&point));
    let coords = (point & 0xffff) | ((point >> 16) & 0xffff0000);
    post(a, 0x20a, 120 << 16, coords);
    post(a, 0x20e, 0xffc4 << 16, coords);
    post(a, 0x100, 65, 1);
    post(a, 0x100, 65, 0x40000001);
    assert window.frame(500);
    assert !a.buttons && !a.mods && !a.key_down(17) && a.key_down(65);
    assert dl.call0(api("GetCapture")) != hwnd;
    let orbit = 0;
    let wheels = 0;
    let repeats = 0;
    for e in a.events {
        if e.kind == window.BUTTON && e.c == window.MIDDLE { orbit += e.d ? 1 : 4; }
        if orbit == 1 && e.kind == window.MOVE && e.a == 35 && e.b == 47 { orbit += 2; }
        if e.kind == window.WHEEL {
            assert e.a == 13 && e.b == 17;
            if e.c == 0 && e.d == -3584 { wheels += 1; }
            if e.c == -1792 && e.d == 0 { wheels += 2; }
        }
        if e.kind == window.KEY && e.a == 65 && e.d { repeats++; }
    }
    assert orbit == 7 && wheels == 3 && repeats == 1;
    post(a, 0x204, 2);
    assert window.frame(500) && a.buttons == window.RIGHT;
    assert dl.call0(api("ReleaseCapture"));
    assert window.frame(500) && !a.buttons;
    dl.call1(api("SetFocus"), b.native_handle());
    assert window.frame(500) && !a.focused && b.focused && !a.key_down(65);

    a.set_visible(false);
    assert window.frame(500) && a.suspended && !a.redraw;
    a.set_visible(true);
    assert window.frame(500) && !a.suspended && a.redraw;
    dl.call2(api("ShowWindow"), hwnd, 6); // SW_MINIMIZE
    assert window.frame(500) && a.suspended && !a.redraw;
    a.set_visible(true);
    assert window.frame(500) && !a.suspended && a.redraw;
    a.set_fullscreen(true);
    a.set_fullscreen(true);
    assert window.frame(500) && a.fullscreen && a.native_handle() == hwnd;
    let changes = 0;
    for e in a.events { if e.kind == window.FULLSCREEN && e.a { changes++; } }
    assert changes == 1;
    try a.resize(357, 219);
    a.set_fullscreen(false);
    assert window.frame(500) && !a.fullscreen && a.width() == 357 && a.height() == 219;
    assert a.native_handle() == hwnd;
    post(a, 16);
    post(a, 16);
    assert window.frame(500) && a.close_requested && a.alive() && !b.close_requested;
    let closes = 0;
    for e in a.events { if e.kind == window.CLOSE { closes++; } }
    assert closes == 1;
    a.close();
    a.close();
    assert !a.native_handle() && b.alive();
    post(b, 16);
    let requests = 0;
    window.run(w => {
        assert w == b && !window.poll();
        for e in w.events {
            if e.kind != window.CLOSE { continue }
            requests++;
            if requests == 1 { w.cancel_close(); post(w, 16); }
        }
    });
    assert requests == 2 && !b.alive() && !window.frame();
    let c = try window.open("New", 75, 43);
    assert c.id != a.id && c.alive() && c.scale() > 0;
    try c.set_scale(64);
    try c.resize(93, 51);
    assert c.width() == 93 && c.height() == 51;
    // A batch larger than the WndProc ring must not drop key or text events.
    for i in 0..300 { post(c, 0x102, 0x03b2); }
    assert window.wait(500) && window.poll();
    let count = 0;
    while true {
        let some(e) = c.poll() else { break }
        if e.kind == window.TEXT && e.a == 0x03b2 { count++; }
    }
    assert count == 300;
    assert dl.call1(api("DestroyWindow"), c.native_handle());
    assert !window.frame(500) && !c.alive() && c.native_handle() == 0;
}

if let { error: e } = exercise() { eprintln(e.message); exit(1) }
println("Win32 windows ok");
