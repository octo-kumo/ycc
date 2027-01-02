// std/ui: drive a window via xdotool on $GUI_DISPLAY or a temporary X server.
// Renderer parity, frame allocation, threads and builds need no window manager.
import fs;
import yt;
import yc;
import std.struct;
import uifont from "../../y/ui_font_data.y";
import uiface from "../../y/std/ui/ui_face.y";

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

// Check paths in font units, not via raster samples. Walk the original
// flag stream and both coordinate streams against every compact point.
def ui_simple_equivalent(src: [byte], p: long, dst: [byte], q: long, base: long, end: long) -> bool {
    let nc = struct.be16(src, p);
    let n = struct.be16(src, p + 8 + nc * 2) + 1;
    let x = p + 12 + nc * 2;
    let flags: [long] = [];
    let xbytes = 0;
    while len(flags) < n {
        let fl: long = src[x];
        x++;
        let run = 1;
        if fl & 8 != 0 { run += src[x]; x++; }
        xbytes += run * (fl & 2 != 0 ? 1 : fl & 16 != 0 ? 0 : 2);
        for i in 0..run { flags += fl; }
    }
    let y = x + xbytes;
    let first = 0;
    q += 10;
    for k in 0..nc {
        let stop = struct.be16(src, p + 10 + k * 2) + 1;
        if dst[q] != stop - first { return false }
        q++;
        let resume = 0;
        for i in first..stop {
            let fl = flags[i];
            let dx = 0;
            let dy = 0;
            if fl & 2 != 0 { dx = ui_short_delta(src[x], fl & 16); x++; }
            else if fl & 16 == 0 { dx = struct.get_i16be(src, x); x += 2; }
            if fl & 4 != 0 { dy = ui_short_delta(src[y], fl & 32); y++; }
            else if fl & 32 == 0 { dy = struct.get_i16be(src, y); y += 2; }
            if dst[q] == 0xff {
                if i != first + 1 { return false }
                resume = q + 3;
                q = base + struct.be16(dst, q + 1);
                if q >= resume - 3 { return false }
            }
            let hi: long = dst[q];
            let ax = 0;
            let ay = 0;
            if hi < 128 {
                ax = hi - 64;
                ay = (dst[q + 1] >> 1) - 64;
                q += 2;
            } else if hi < 192 {
                let v = (struct.be16(dst, q) - 0xa000) >> 2;
                if dst[q + 1] & 2 != 0 { ay = v; } else { ax = v; }
                q += 2;
            } else if hi < 224 {
                ax = ((struct.be16(dst, q) - 0xc000) >> 3) - 512;
                ay = ((struct.be16(dst, q + 1) >> 1) & 1023) - 512;
                q += 3;
            } else {
                ax = ((struct.be32(dst, q) - 0xe0000000) >> 15) - 4096;
                ay = ((struct.be16(dst, q + 2) >> 1) & 16383) - 8192;
                q += 4;
            }
            if dx != ax || dy != ay || (dst[q - 1] & 1) != (fl & 1) { return false }
        }
        if resume { q = resume; }
        first = stop;
    }
    q == end
}

def ui_short_delta(v: byte, positive: long) -> long { positive ? v as long : -(v as long) }

// Composite glyphs, bounds, cmap, metrics headers, licenses, etc. stay
// byte-identical. Check each advance, including faces with a repeated tail.
def ui_font_equivalent(raw: str, stored: str, extra = "") -> bool {
    if !stored.starts_with("YUI3") { return false }
    let src = bytes(raw);
    let dst = b"";
    uiface.unpack(stored, dst);
    if extra != "" {
        if !extra.starts_with("YUI+") { return false }
        let base = struct.be16(bytes(stored), 10);
        let tables = from_bytes(dst[:base]);
        let address = ptr_addr(&dst[0]);
        uiface.unpack(extra, dst);
        if ptr_addr(&dst[0]) != address || from_bytes(dst[:base]) != tables { return false }
    }
    let data = from_bytes(dst);
    if !data.starts_with("YUI2") || len(stored) + len(extra) >= len(data) || len(data) >= len(raw) { return false }
    let glyphs = 0;
    let kern = 0;
    let loca = 0;
    let glyf = 0;
    let hmtx = 0;
    let head = 0;
    let widths = 0;
    for i in 0..struct.be16(src, 4) {
        let r = 12 + 16 * i;
        let tag = raw[r:r + 4];
        let a = struct.be32(src, r + 8);
        let b = struct.be32(dst, r + 8);
        if data[r:r + 4] != tag { return false }
        if tag == "kern" { kern = r; continue }
        if tag == "loca" { loca = r; continue }
        if tag == "glyf" { glyf = r; continue }
        if tag == "hmtx" { hmtx = r; continue }
        if tag == "head" { head = a }
        if tag == "hhea" { widths = struct.be16(src, a + 34) }
        if tag == "maxp" { glyphs = struct.be16(src, a + 4) }
        if raw[a:a + struct.be32(src, r + 12)] != data[b:b + struct.be32(dst, r + 12)] { return false }
    }
    if struct.be32(dst, hmtx + 12) != widths * 2 || struct.be32(dst, loca + 12) != 2 * (glyphs + 1) { return false }
    let old_loc = struct.be32(src, loca + 8);
    let new_loc = struct.be32(dst, loca + 8);
    let old_base = struct.be32(src, glyf + 8);
    let new_base = struct.be32(dst, glyf + 8);
    let old_metrics = struct.be32(src, hmtx + 8);
    let new_metrics = struct.be32(dst, hmtx + 8);
    let use_min = struct.be16(src, head + 16) & 2 != 0;
    let metric = old_metrics;
    for g in 0..glyphs {
        if g < widths {
            if struct.be16(src, metric) != struct.be16(dst, new_metrics + 2 * g) { return false }
            metric += 2;
        }
        let a = old_base + 2 * struct.be16(src, old_loc + g * 2);
        let b = new_base + struct.be16(dst, new_loc + g * 2);
        let ae = old_base + 2 * struct.be16(src, old_loc + g * 2 + 2);
        let be = new_base + struct.be16(dst, new_loc + g * 2 + 2);
        let bearing = use_min && b != be ? struct.be16(dst, b + 2) : 0;
        if struct.be16(src, metric) != bearing { return false }
        metric += 2;
        if a == ae || struct.get_i16be(src, a) < 0 {
            if raw[a:ae] != data[b:be] { return false }
        } else if raw[a:a + 10] != data[b:b + 10] || !ui_simple_equivalent(src, a, dst, b, new_base, be) {
            return false
        }
    }
    // Unsupported loca formats stay on the ordinary sfnt path.
    let wider = raw[:head + 51] + chr(1) + raw[head + 52:];
    if uifont.ui_font_data(wider) != wider { return false }
    // Never lose a non-derivable side bearing, even for a blank glyph.
    let other_lsb = raw[:old_metrics + 2] + chr(src[old_metrics + 2] ^ 1) + raw[old_metrics + 3:];
    if uifont.ui_font_data(other_lsb) != other_lsb { return false }
    if !kern { return true }
    // Compare the class table with every pair in the original sorted list,
    // including absent pairs.
    let old = struct.be32(src, kern + 8);
    // A different subtable format must stay on the ordinary sfnt path.
    let other = raw[:old + 8] + chr(2) + raw[old + 9:];
    if uifont.ui_font_data(other) != other { return false }
    let p = old + 18;
    let end = p + 6 * struct.be16(src, old + 10);
    let k = struct.be32(dst, kern + 8);
    let stride = struct.be16(dst, k);
    let palette = k + struct.be16(dst, k + 2);
    for a in 0..glyphs {
        let row = k + 4 + 2 * glyphs + stride * dst[k + 4 + a];
        for b in 0..glyphs {
            let expected = 0;
            if p < end && struct.be32(src, p) == (a << 16 | b) {
                expected = struct.get_i16be(src, p + 4);
                p += 6;
            }
            let cell = dst[row + dst[k + 4 + glyphs + b]];
            if struct.get_i16be(dst, palette + 2 * cell) != expected { return false }
        }
    }
    p == end
}

// Check the actual embedded assets rather than depending on symbols or a size ceiling.
def ui_fonts() {
    let d = yt.tmp_dir("ui-fonts");
    defer fs.remove_all(d);
    let bin = d + "/a";
    let r = yc.compile(compiler(), ["-Osize"], yc.ROOT + "/test/ui/fonts.y", bin, 60);
    if (r.code != 0) { yt.fail("build ui fonts", yt.clip(r.out, 400)); return; };
    let image = yt.read(bin);
    let assets = yc.ROOT + "/src/y/std/ui/assets/";
    let needed = set{ "Inter-Regular.ttf", "Rounded-ExtraBold.ttf" };
    foreach (file in needed.to_array() + ["Mono-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf", "Serif-Bold.ttf", "Lucide.ttf", "icons.txt"]) {
        let raw = yt.read(assets + file);
        let data = raw;
        if file.ends_with(".ttf") {
            data = uifont.ui_font_data(raw);
            yt.check("ui font tables " + file, raw != "" && ui_font_equivalent(raw, data), file);
        };
        let reached = needed.has(file);
        yt.check("ui font reachability " + file, data != "" && image.contains(data) == reached &&
            image.contains(raw) == (reached && data == raw), file);
    };
    // Updating a detached surface must not pull in the window loop or renderer.
    foreach (marker in ["XOpenDisplay", "XcursorLibraryLoadCursor", "eglGetCurrentContext", "UI_BACKEND", "UI_PLATFORM", "UI_SHOT"]) {
        yt.check("ui detached surface omits " + marker, !image.contains(marker), marker);
    };
    let run = yc.run_bin(bin, ["→─"], "", 30);
    yt.check("ui dynamic fallback and atlas reset", run.code == 0, yt.clip(run.out, 400));

    let mono = yt.read(assets + "Mono-Regular.ttf");
    let regular = yt.read(assets + "Inter-Regular.ttf");
    let fallback = uifont.ui_font_data(mono, regular);
    let more = uifont.ui_font_data(mono, regular, true);
    yt.check("ui split Mono tables", ui_font_equivalent(mono, fallback, more), "Mono-Regular.ttf");
    yt.check("ui fallback only", image.contains(fallback) && !image.contains(more), "Mono-Regular.ttf");
    yt.check("ui unknown primary keeps all glyphs", uifont.ui_font_data(mono, "invalid") == uifont.ui_font_data(mono), "Mono-Regular.ttf");
    let build = yc.compile(compiler(), ["-Osize"], yc.ROOT + "/test/ui/mono.y", bin, 60);
    if (build.code != 0) { yt.fail("build ui mono", yt.clip(build.out, 400)); return; };
    let full = yt.read(bin);
    yt.check("ui Mono adds outlines only", full.contains(fallback) && full.contains(more) &&
        !full.contains(mono) && !full.contains(uifont.ui_font_data(mono)), "Mono-Regular.ttf");
    for selector in ["mono", "button", "textarea"] {
        let late = yc.run_bin(bin, [selector], "", 30);
        yt.check("ui late Mono via " + selector, late.code == 0, yt.clip(late.out, 400));
    }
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
        yt.case_of("gui", "ui-threads", ui_threads), yt.case_of("gui", "ui-fonts", ui_fonts),
        yt.case_of("gui", "ui-examples", ui_examples)]
};

export { cases };
