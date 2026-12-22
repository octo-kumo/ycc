// A real window through user32 and gdi32, called from Y (std/gui.y over the y_os_gui_* names
// and the window-procedure trampoline of arch/wgui.s): it opens, takes the pixel buffer,
// presents it whole and in part, and sees what the system says about it. The run happens in
// a logon session with no visible desktop (ssh), whose windows do not keep what is drawn into
// them, so the check is `verify_present`: the same blit code into a memory bitmap, read back.
import gui;

println(gui.on_windows());
let w = gui.open("ytest gui window", 320, 200);
if (w == none) {
    println("no window");
    exit(1);
};
let win = w!;
println(gui.backend_name(gui.backend(win)));
println(win.win32 != none && win.x11 == none);
println(win.width, "x", win.height);

let y = 0;
while (y < 200) {
    let x = 0;
    while (x < 320) {
        gui.fill(win, x, y, 1, 1, (x & 255) | ((y & 255) << 8) | (((x + y) & 255) << 16));
        x += 1;
    };
    y += 1;
};
gui.present(win);
gui.text(win, 2, 2, "Hello, Windows", 0xffffff, 0x000000);
gui.cell(win, 5, 5, 0x2588, 0xff0000, 0);
gui.cell(win, 6, 5, 0x2580, 0xff0000, 0x00ff00);
gui.present(win);
println(gui.verify_present(win));

// the message loop: poll drains whatever the system queued (a paint, activation) without waiting
let i = 0;
while (i < 10) {
    while (win.poll() != none) { };
    gui.wait(win, 10);
    i += 1;
};
println(win.alive);

// a resize asked for arrives as an event, with a pixel buffer of the new size
gui.resize(win, 400, 240);
let got = false;
i = 0;
while (i < 50 && !got) {
    if let some(ev) = win.poll() {
        if let gui.Resize r = ev { got = r.width == 400 && r.height == 240; };
    };
    gui.wait(win, 20);
    i += 1;
};
println(got, " ", win.width, "x", win.height);
gui.clear(win, 0x336699);
gui.present(win);
println(gui.verify_present(win));

// Exercise the real window procedure in session 0 without a foreground desktop.
// WM_RBUTTON* uses MK_RBUTTON = 2, not the public BTN_RIGHT mask.
while (win.poll() != none) { };
let send = os_call("y_os_gui_sym", "user32.dll\x00", "SendMessageW\x00");
let msg: [long; 4] = [0; 4];
msg[0] = win.win32!.hwnd;
def send_message(id: long, wp: long, lp: long) -> void {
    msg[1] = id;
    msg[2] = wp;
    msg[3] = lp;
    os_call("y_os_gui_call", send, &msg[0], 4);
};
send_message(0x204, 2, (17 << 16) | 13);
send_message(0x200, 2, (21 << 16) | 19);
send_message(0x205, 0, (21 << 16) | 19);
send_message(0x100, gui.K_F1, 0x40000001);
send_message(0x102, 0xd83c, 1);
send_message(0x102, 0xdf08, 1);
send_message(16, 0, 0);
let delivered = 0;
while (true) {
    let next = win.poll();
    if (next == none) { break; };
    match next! {
        gui.Button b => {
            if (b.button == gui.BTN_RIGHT && b.down && delivered == 0 && win.buttons == gui.BTN_RIGHT) { delivered = 1; };
            if (b.button == gui.BTN_RIGHT && !b.down && delivered == 2 && win.buttons == 0) { delivered = 3; };
        },
        gui.Move m => {
            if (delivered == 1 && m.buttons == gui.BTN_RIGHT && m.x == 19 && m.y == 21) { delivered = 2; };
        },
        gui.Key k => { if (delivered == 3 && k.key == gui.K_F1 && k.down && k.repeat) { delivered = 4; }; },
        gui.Character c => { if (delivered == 4 && c.codepoint == 0x1f308) { delivered = 5; }; },
        gui.Close => { if (delivered == 5 && win.alive) { delivered = 6; }; },
        _ => { }
    };
};
println("typed events ", delivered == 6);

gui.set_title(win, "renamed");
gui.close(win);
println(win.alive);
