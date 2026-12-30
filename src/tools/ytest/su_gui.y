// std/ui: drive a window via xdotool on $GUI_DISPLAY or a temporary X server.
// Renderer parity, frame allocation, threads and builds need no window manager.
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
    let env = ["DISPLAY=" + srv.display, "UI_PLATFORM=x11", "UI_BACKEND=soft", "UI_SCALE=1"];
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

// Use an explicitly selected test compositor, never the desktop by accident.
def wayland() {
    let socket = yt.env("GUI_WAYLAND_DISPLAY", "");
    if (socket == "") { yt.skip("ui Wayland", "set GUI_WAYLAND_DISPLAY to a test compositor socket"); return; };
    let d = yt.tmp_dir("ui-wayland");
    let bin = d + "/window";
    let r = yc.compile(compiler(), [], yc.ROOT + "/test/ui/wayland.y", bin, 60);
    if (r.code != 0) { yt.fail("build Wayland window", yt.clip(r.out, 400)); }
    else {
        foreach (mode in ["soft", "gpu"]) {
            let c = yt.cmd([bin]);
            c.timeout = 15;
            c.merge = true;
            c.env = ["WAYLAND_DISPLAY=" + socket, "DISPLAY=", "UI_PLATFORM=" + (mode == "soft" ? "wayland" : "auto"), "UI_BACKEND=" + mode];
            let run = yt.run(c);
            let ok = run.out.contains("Wayland, software") || (mode == "gpu" && run.out.contains("Wayland, OpenGL ES"));
            yt.check("ui Wayland " + mode, run.code == 0 && ok, yt.clip(run.out, 400));
        };
    };
    fs.remove_all(d);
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

// Every example builds for every target, warning-free. The to-do list and the
// stateful example retain strings and callbacks beyond the frame.
def ui_examples() {
    let d = yt.tmp_dir("ui-examples");
    foreach (f in yt.files(yc.ROOT + "/examples/ui", "", ".y")) {
        let name = f[f.last_index_of("/") + 1:len(f) - 2];
        foreach (t in ["--target=linux", "--arch=aarch64", "--target=win", "--target=web", "--target=macos"]) {
            let flags = if (name == "todo" || name == "workspace") { [t] } else { [t, "--gc=never"] };
            // Web and macOS builds write directories.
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
        yt.skip("ui window", "no X server: set GUI_DISPLAY or install Xvfb (or weston and Xwayland)");
        fs.remove_all(W);
        return;
    };
    ui_case(srv);
    stop_server(srv);
    fs.remove_all(W);
};

def cases() -> [yt.Case] {
    [yt.case_of("gui", "x11", x11), yt.case_of("gui", "wayland", wayland),
        yt.case_of("gui", "ui-leak", ui_leak), yt.case_of("gui", "ui-parity", ui_parity),
        yt.case_of("gui", "ui-threads", ui_threads),
        yt.case_of("gui", "ui-examples", ui_examples)]
};

export { cases };
