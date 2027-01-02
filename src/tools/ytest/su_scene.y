// Explicit GPU integration, not part of `all`. A missing driver or private
// display is a failure here, not a silently skipped rendering assertion.
import std.fs;
import std.path;
import yt;
import yc;

export { cases };

def exercise(file: str, display: bool, capture: bool) -> void {
    let name = path.basename(file)
    let bin = yt.tmp("scene")
    let build = yc.compile(yc.YCC, [], file, bin, 60)
    if build.code != 0 { yt.fail(name, f"build exit {build.code}: " + yt.clip(build.out, 512)); return }
    let args = [bin]
    if display {
        // window_x11 drives the server with xdotool. Never use the user's display.
        // Some cases reopen the display immediately after the last client
        // disconnects. Don't race Xvfb resetting between those connections.
        args = ["xvfb-run", "-a", "-s", "-screen 0 1280x1024x24 -noreset", bin]
        if name == "window_x11.y" { args += "--private-display" }
        if name == "instancing.y" { args += "--window" }
    }
    let image = yt.tmp("capture") + ".png"
    if capture { args += ["--capture", image] }
    let cmd = yt.cmd(args)
    cmd.timeout = 90 * yt.SCALE
    cmd.merge = true
    let run = yt.run(cmd)
    let ok = run.code == 0 && (!capture || fs.is_file(image))
    if ok && !yt.QUIET && run.out != "" { yt.say(run.out.trim()) }
    yt.check(name, ok, f"exit {run.code}: " + yt.clip(run.out, 512));
}

def group(display: bool) -> void {
    let files = yt.files(yc.ROOT + "/test/scene", "", ".y")
    if !files.length { yt.fail("scene", "no integration tests found"); return }
    for file in files {
        let windowed = file.ends_with("_x11.y") || file.ends_with("/gfx_windows.y")
        if windowed == display || file.ends_with("/instancing.y") { exercise(file, display, false) }
    }
    if !display { exercise(yc.ROOT + "/examples/scene/main.y", false, true) }
}

def cases() -> [yt.Case] {
    [yt.case_of("scene", "headless", () => group(false)), yt.case_of("scene", "x11", () => group(true))]
}
