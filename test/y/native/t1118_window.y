// Standalone event processing and both loop styles, no display or renderer.
import std.window;

def manual() -> Result<void, window.Error> {
    assert window.headless(0, 10) is Err<window.Error>;
    assert window.headless(20, -1) is Err<window.Error>;
    assert window.headless(1 << 60, 2) is Err<window.Error>;
    assert window.headless(10, 10, 0) is Err<window.Error>;
    let small = try window.headless(13, 9, scale: 32);
    assert small.width() == 7 && small.logical_width() == 13;
    try small.resize(14, 10);
    assert small.width() == 7 && small.logical_width() == 14;
    small.close();
    let a = try window.headless(200, 100);
    defer a.close();
    let b = try window.headless(200, 100, scale: 96);
    defer b.close();
    assert a.id != b.id && a.is_headless() && b.alive();
    assert a.native_handle() == 0 && a.x_display() == 0 && a.visual_id() == 0;
    assert a.width() == 200 && b.width() == 300 && b.height() == 150;
    assert b.logical_width() == 200 && b.logical_height() == 100;
    assert b.scale() == 96 && b.dpi() == 144;
    assert window.frame() && a.redraw && b.redraw;
    assert !window.poll();
    assert !window.wait(1);
    try a.set_title("Hello, 窓");
    try a.set_cursor(window.HAND);
    assert a.title == "Hello, 窓" && b.title == "" && a.cursor == window.HAND;
    assert a.set_title("bad\0title") is Err<window.Error>;
    assert a.resize(0, 10) is Err<window.Error>;
    try b.resize(160, 120);
    assert window.poll() && !a.redraw && b.redraw;
    assert len(a.events) == 0 && len(b.events) == 1;
    let size = b.events[0];
    assert size.kind == window.RESIZE && size.a == 240 && size.b == 180 && size.c == 96;
    try b.set_scale(128);
    assert b.width() == 240 && b.logical_width() == 120;
    assert window.frame() && len(b.events) == 1;
    assert a.send(window.FOCUS, 1);
    assert a.send(window.KEY, 65, 1, window.SHIFT);
    assert a.send(window.TEXT, 0x3b2);
    assert b.send(window.MOVE, 3, 6);
    assert b.send(window.MOVE, 20, 10);
    assert b.send(window.BUTTON, 20, 10, window.LEFT, 1);
    assert !b.send(window.RESIZE, 0, 0, 64);
    assert !b.send(window.TEXT, 0xd800);
    assert window.frame();
    assert a.focused && a.key_down(65) && a.mods == window.SHIFT && !b.focused && !b.key_down(65);
    assert b.buttons == window.LEFT && b.mouse_x == 20 && b.mouse_y == 10 && a.buttons == 0;
    assert len(b.events) == 2 && b.events[0].kind == window.MOVE;
    assert len(a.events) == 3 && a.events[2].a == 0x3b2;
    assert a.send(window.FOCUS, 0);
    assert b.send(window.FOCUS, 0);
    assert window.frame();
    assert !a.key_down(65) && a.mods == 0 && !a.focused && b.buttons == 0;
    assert !window.poll();
    b.set_fullscreen(true);
    b.set_visible(false);
    assert window.frame() && b.fullscreen && b.suspended && !b.redraw;
    b.invalidate();
    assert !window.poll();
    b.set_visible(true);
    assert window.frame() && b.redraw && !b.suspended;
    b.set_fullscreen(true);
    assert !window.poll();
    b.set_fullscreen(false);
    assert window.frame() && !b.fullscreen && len(b.events) == 1;
    assert b.events[0].kind == window.FULLSCREEN && b.events[0].a == 0;
    assert b.width() == 240 && b.height() == 180;
    b.invalidate_after(2);
    assert window.frame(500) && b.redraw && !a.redraw;
    assert !window.frame();
    b.close();
    b.close();
    assert !b.alive() && a.alive() && !b.send(window.CLOSE);
    assert b.resize(10, 5) is Err<window.Error>;
    assert a.send(window.WHEEL, 7, 9, 0, -64);
    let wheel = a.poll()!;
    assert wheel.kind == window.WHEEL && wheel.d == -64 && a.poll() == none;
    a.request_close();
    assert a.close_requested && a.alive() && a.poll()!.kind == window.CLOSE;
    a.close();
    assert !window.frame();
}

def managed() -> Result<void, window.Error> {
    let editor = try window.headless(250, 120);
    let preview = try window.headless(80, 40, 128);
    let edits = 0;
    let previews = 0;
    window.run(w => {
        assert !window.poll();
        if w == editor {
            edits++;
            if edits == 1 {
                w.request_close();
            } else {
                assert w.poll()!.kind == window.CLOSE && w.poll() == none;
                if edits == 2 { w.cancel_close(); w.invalidate(); w.request_close(); }
            }
        } else {
            previews++;
            if editor.alive() { w.invalidate() } else { w.close() }
        }
    });
    assert edits == 3 && previews == 3 && !editor.alive() && !preview.alive();
    let first = try window.headless(60, 60);
    let second = try window.headless(80, 40);
    let calls = 0;
    window.run(w => {
        calls++;
        assert w == first;
        second.close();
        w.close();
    });
    assert calls == 1;
}

if let { error: e } = manual() { eprintln(e.message); exit(1); }
if let { error: e } = managed() { eprintln(e.message); exit(1); }
println("window ok");
