// su_gui.y -- std/gui against a real window system.
//
// The headless window (test/y/native/t435_gui_headless.y) and the Win32 window (test/pe/guiwin.y,
// `ytest pe-fixtures`) are checked elsewhere. Here the X11 backend meets an X server: the window
// is opened, what is presented is what the server holds (GetImage), a resize comes back as an
// event, and what a person does with it -- typing, a click, the wheel, the window manager's
// close -- comes back as events (xdotool plays the person, python-xlib the window manager).
//
// The X server is $GUI_DISPLAY (a display that is up, ":0"), else one started for the run: Xvfb,
// or Xwayland under a headless weston. Without any of them, or without xdotool and python-xlib
// for the input half, the parts that need them are skipped with the reason.
//
// std/ui is here too: a window of its own under the same server, both renderers compared
// pixel by pixel, 24,000 frames that must leave no block behind, and its examples, built
// for every target. Its behaviour (native/t705_ui.y) needs no display.
import fs;
import yt;
import yc;

let W = "";

def compiler() -> str { if (yc.have_ycc()) { yc.YCC } else { yc.CYCC } };

// A display number no other run is likely to use, and the socket that says it is up.
def socket_up(n: long) -> bool { fs.exists("/tmp/.X11-unix/X" + n as str) };

def wait_socket(n: long, secs: long) -> bool {
    let i = 0;
    while (i < secs * 10 && !socket_up(n)) {
        yt.sleep_us(100000);
        i += 1;
    };
    socket_up(n)
};

type Server = { display: str, procs: [yt.Proc] };

// A socket can exist while the server has already died (a broken DRM driver
// aborts Xvfb): ask the server itself before treating the display as up.
def display_ok(d: str) -> bool {
    if (!yt.have("xdotool")) { return true; };
    let c = yt.cmd(["xdotool", "getdisplaygeometry"]);
    c.merge = true;
    c.timeout = 10;
    c.env = ["DISPLAY=" + d];
    yt.run(c).code == 0
};

// Start an X server for the run; display "" when there is none to be had.
def x_server() -> Server {
    let procs: [yt.Proc] = [];
    let ext = yt.env("GUI_DISPLAY", "");
    if (ext != "") { return { display: ext, procs: procs }; };
    let n = 90 + yt.getpid() % 100;
    if (yt.have("Xvfb")) {
        let c = yt.cmd(["Xvfb", ":" + n as str, "-screen", "0", "1024x768x24", "-nolisten", "tcp", "-ac"]);
        c.timeout = 120;
        c.merge = true;
        procs += yt.start(c);
        if (wait_socket(n, 8) && display_ok(":" + n as str)) { return { display: ":" + n as str, procs: procs }; };
    };
    if (yt.have("weston") && yt.have("Xwayland")) {
        let rt = W + "/xdg";
        fs.make_dirs(rt);
        yt.exe(["chmod", "700", rt]);
        let sock = "ytest-wl-" + n as str;
        let wc = yt.cmd(["weston", "--backend=headless", "--socket=" + sock, "--width=1024", "--height=768"]);
        wc.timeout = 120;
        wc.merge = true;
        wc.env = ["XDG_RUNTIME_DIR=" + rt];
        procs += yt.start(wc);
        let i = 0;
        while (i < 80 && !fs.exists(rt + "/" + sock)) {
            yt.sleep_us(100000);
            i += 1;
        };
        let xc = yt.cmd(["Xwayland", ":" + n as str, "-geometry", "1024x768", "-ac", "-noreset"]);
        xc.timeout = 120;
        xc.merge = true;
        xc.env = ["XDG_RUNTIME_DIR=" + rt, "WAYLAND_DISPLAY=" + sock];
        procs += yt.start(xc);
        if (wait_socket(n, 10) && display_ok(":" + n as str)) { return { display: ":" + n as str, procs: procs }; };
    };
    foreach (p in procs) { yt.kill(p); yt.wait(p); };
    { display: "", procs: [] }
};

def stop_server(s: Server) {
    foreach (p in s.procs) {
        yt.kill(p);
        yt.wait(p);
    };
};

def build(name: str) -> str {
    let out = W + "/" + name;
    let r = yc.compile(compiler(), [], yc.ROOT + "/test/gui/" + name + ".y", out, 60);
    if (r.code != 0) {
        yt.fail("build " + name, yt.clip(r.out, 300));
        return "";
    };
    // the two copies of the compiler write the same bytes
    let c = yc.compile(yc.CYCC, [], yc.ROOT + "/test/gui/" + name + ".y", out + ".c", 60);
    yt.check("compiler parity " + name, c.code == 0 && yt.same_file(out, out + ".c"), yt.clip(c.out, 200));
    out
};

def window_case(srv: Server) {
    let bin = build("x11");
    if (bin == "") { return; };
    let c = yt.cmd([bin]);
    c.merge = true;
    c.timeout = 30;
    c.mem_kb = yc.PROG_MEM_KB;
    c.env = ["DISPLAY=" + srv.display];
    let r = yt.run(c);
    let want = yt.read(yc.ROOT + "/test/gui/x11.expected");
    yt.check("x11 window", r.out == want, yt.first_diff(want, r.out));
};

def input_case(srv: Server) {
    if (!yt.have("xdotool")) {
        yt.skip("x11 input", "no xdotool to play the person");
        return;
    };
    if (!yt.have("python3")) {
        yt.skip("x11 input", "no python3 to play the window manager");
        return;
    };
    let bin = build("x11_input");
    if (bin == "") { return; };
    let outp = W + "/input.out";
    let c = yt.cmd([bin]);
    c.merge = true;
    c.timeout = 40;
    c.mem_kb = yc.PROG_MEM_KB;
    c.out = outp;
    c.env = ["DISPLAY=" + srv.display];
    let p = yt.start(c);
    let i = 0;
    while (i < 100 && !yt.read(outp).contains("ready")) {
        yt.sleep_us(100000);
        i += 1;
    };
    let env = ["DISPLAY=" + srv.display];
    let steps: [[str]] = [["mousemove", "40", "50"], ["key", "a"], ["key", "shift+b"], ["key", "ctrl+c"], ["key", "Left"],
        ["key", "Return"], ["key", "Escape"], ["key", "BackSpace"], ["click", "1"], ["mousedown", "3"],
        ["mousemove", "60", "70"], ["mouseup", "3"], ["mousemove", "40", "50"], ["click", "4"], ["click", "5"]];
    foreach (s in steps) {
        // A window manager can place the client away from the root origin.
        let args = if (s[0] == "mousemove") {
            ["search", "--name", "^ytest gui x11 input$", "mousemove", "--window", "%1", s[1], s[2]]
        } else { s };
        let xc = yt.cmd(["xdotool"] + args);
        xc.env = env;
        xc.timeout = 10;
        yt.run(xc);
        yt.sleep_us(120000);
    };
    yt.sleep_us(300000);
    // the window manager's close button
    let pc = yt.cmd(["python3", yc.ROOT + "/test/gui/xclose.py", "ytest gui x11 input"]);
    pc.env = env;
    pc.merge = true;
    pc.timeout = 20;
    let pr = yt.run(pc);
    if (pr.code != 0 && pr.out.contains("No module named")) {
        yt.kill(p);
        yt.wait(p);
        yt.skip("x11 input", "python-xlib is not installed");
        return;
    };
    yt.wait(p);
    let want = yt.read(yc.ROOT + "/test/gui/x11_input.expected");
    let got = yt.read(outp);
    yt.check("x11 input", got == want, yt.first_diff(want, got));
};

// A person at a std/ui window: typing, Enter, a click, a shortcut.
def ui_case(srv: Server) {
    if (!yt.have("xdotool")) {
        yt.skip("ui window", "no xdotool to play the person");
        return;
    };
    let bin = W + "/window";
    let r = yc.compile(compiler(), [], yc.ROOT + "/test/ui/window.y", bin, 60);
    if (r.code != 0) {
        yt.fail("build ui window", yt.clip(r.out, 300));
        return;
    };
    let outp = W + "/ui.out";
    let env = ["DISPLAY=" + srv.display, "UI_BACKEND=soft", "UI_SCALE=1"];
    let c = yt.cmd([bin]);
    c.merge = true;
    c.timeout = 40;
    c.mem_kb = yc.PROG_MEM_KB;
    c.out = outp;
    c.env = env;
    let p = yt.start(c);
    // Each step waits for what the one before it printed.
    // Without a window manager the keys go to the window under the pointer.
    let steps: [[str]] = [["ready", "search", "--name", "^ytest ui$", "mousemove", "--window", "%1", "200", "250"], ["", "type", "Buy bread"], ["", "key", "Return"], ["added Buy", "type", "Call Ann"], ["", "key", "Return"],
        ["added Call", "search", "--name", "^ytest ui$", "mousemove", "--window", "%1", "30", "76"], ["", "click", "1"], ["done", "key", "ctrl+q"]];
    foreach (s in steps) {
        let i = 0;
        while (i < 100 && s[0] != "" && !yt.read(outp).contains(s[0])) {
            yt.sleep_us(50000);
            i += 1;
        };
        yt.sleep_us(100000);
        let xc = yt.cmd(["xdotool"] + s[1:]);
        xc.env = env;
        xc.timeout = 10;
        yt.run(xc);
    };
    yt.wait(p);
    let want = yt.read(yc.ROOT + "/test/ui/window.expected");
    let got = yt.read(outp);
    yt.check("ui window", got == want, yt.first_diff(want, got));
};

// Thousands of frames of typing, menus, lists and toasts, without a collector.
def ui_leak() {
    let d = yt.tmp_dir("ui-leak");
    let r = yc.compile(compiler(), ["--gc=never"], yc.ROOT + "/test/ui/leak.y", d + "/a", 60);
    if (r.code != 0) { yt.fail("ui leak", yt.clip(r.out, 400)); }
    else {
        let run = yc.run_bin(d + "/a", [], "", 60);
        yt.check("ui leaves no block behind", run.code == 0, yt.clip(run.out, 400));
    };
    fs.remove_all(d);
};

// The GPU, a second thread and a collection at every allocation.
def ui_threads() {
    let d = yt.tmp_dir("ui-threads");
    let r = yc.compile(compiler(), ["--gc=stress"], yc.ROOT + "/test/ui/threads.y", d + "/a", 60);
    if (r.code != 0) { yt.fail("ui threads", yt.clip(r.out, 400)); }
    else {
        let c = yt.cmd([d + "/a"]);
        c.merge = true;
        c.timeout = 60;
        c.env = ["UI_BACKEND=gpu"];
        let run = yt.run(c);
        yt.check("ui draws while a thread allocates", run.code == 0 && run.out == "true true\n", yt.clip(run.out, 400));
    };
    fs.remove_all(d);
};

// The picture of the software renderer and of the GPU. The test looks inside the library,
// so it gets a copy of the sources instead of the std pack.
def ui_parity() {
    let d = yt.tmp_dir("ui-parity");
    yt.exe(["cp", "-r", yc.ROOT + "/src/y/std/ui/.", yc.ROOT + "/test/ui/parity.y", d]);
    let r = yc.compile(compiler(), [], d + "/parity.y", d + "/a", 60);
    if (r.code != 0) { yt.fail("ui parity", yt.clip(r.out, 400)); }
    else {
        let run = yc.run_bin(d + "/a", [], "", 60);
        if (run.out.contains("no GPU here")) { yt.skip("ui parity", "no GPU"); }
        else { yt.check("ui renderers agree", run.code == 0, yt.clip(run.out, 600)); };
    };
    fs.remove_all(d);
};

// Every example builds for every target, warning-free. Only the to-do list, which keeps
// records with strings in them, is allowed to need the collector.
def ui_examples() {
    let d = yt.tmp_dir("ui-examples");
    foreach (f in yt.files(yc.ROOT + "/examples/ui", "", ".y")) {
        let name = f[f.last_index_of("/") + 1:len(f) - 2];
        foreach (t in ["--target=linux", "--arch=aarch64", "--target=win", "--target=web"]) {
            let flags = if (name == "todo") { [t] } else { [t, "--gc=never"] };
            // a web build writes a directory
            let r = yc.compile(compiler(), flags, f, d + "/" + name + t, 60);
            yt.check("ui example " + name + " " + t, r.code == 0 && r.out == "", yt.clip(r.out, 300));
        };
    };
    fs.remove_all(d);
};

def x11() {
    W = yt.tmp_dir("gui");
    let srv = x_server();
    if (srv.display == "") {
        yt.skip("x11 window", "no X server: set GUI_DISPLAY or install Xvfb (or weston and Xwayland)");
        fs.remove_all(W);
        return;
    };
    window_case(srv);
    input_case(srv);
    ui_case(srv);
    stop_server(srv);
    fs.remove_all(W);
};

// The X11 programs are one case: they share a server that starts and stops with them.
def cases() -> [yt.Case] {
    [yt.case_of("gui", "x11", x11), yt.case_of("gui", "ui-leak", ui_leak), yt.case_of("gui", "ui-parity", ui_parity),
        yt.case_of("gui", "ui-threads", ui_threads),
        yt.case_of("gui", "ui-examples", ui_examples)]
};

export { cases };
