import std.fs;
import std.io;
import std.tui;
if (target.os == "web") {
    // The web host lacks openat2 and fstatfs. A borrowed stdin can
    // expose the host's /proc, so use a closed descriptor for mount_id.
    println((if let { value: _v } = (fs.open_path("/")) { some(_v) } else { none }) == none);
    println((if let { value: _v } = (fs.mount_id(fs.from_fd(-1))) { some(_v) } else { none }) == none);
    match fs.space(fs.from_fd(0)) {
        { error: err } => println(err.code == -38),
        { value: _ } => println(false)
    };
    println(target.arch == "wasm32");
} else if (target.os == "windows") {
    println((if let { value: _v } = (fs.open_path("/")) { some(_v) } else { none }) == none);
    let file = fs.from_fd(0);
    println((if let { value: _v } = (fs.mount_id(file)) { some(_v) } else { none }) == none);
    match fs.space(file) {
        { error: err } => println(err.code == -38),
        { value: _ } => println(false)
    };
    println(target.arch == "x64");
} else {
    let f = (if let { value: _v } = (fs.open_path("/")) { some(_v) } else { none })!;
    println((if let { value: _v } = (fs.mount_id(f)) { some(_v) } else { none })! > 0);
    match fs.space(f) {
        { value: info } => println(info.total > 0),
        { error: err } => println(err.code)
    };
    println(fs.close(f) is Ok<void>);
    println((if let { value: _v } = (fs.open_path("/proc/self")) { some(_v) } else { none }) == none);
};
let s = sem(1);
println(wait_for(s, 0), " ", wait_for(s, 1));
let worker = spawn { sleep(10); post s; 7 };
println(wait_for(s, 500), " ", join worker);
println(tui.cell_width("é写真👨‍👩‍👧‍👦"), " ", tui.cell_width("\x1b[31mA\x1b[0m"), " ", tui.cell_width("\xff"));
println(tui.clip_left("a写真", 3), " ", tui.clip_right("é写真", 3));
println(target.os == "linux" || target.os == "windows" || target.os == "web", " ",
    target.arch == "x64" || target.arch == "aarch64" || target.arch == "wasm32");
