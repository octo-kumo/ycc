import std.fs;
import std.io;
import std.linux;
import std.tui;
if (target.os == "web") {
    // The web host lacks openat2 and fstatfs. A borrowed stdin can
    // expose the host's /proc, so use a closed descriptor for mount_id.
    println(fs.file_option(linux.open_path("/")) == none);
    println(io.count_option(linux.mount_id(fs.from_fd(-1))) == none);
    match fs.space(fs.from_fd(0)) {
        io.Err err => println(err.error.code == -38),
        fs.SpaceInfo => println(false)
    };
    println(target.arch == "wasm32");
} else if (target.os == "windows") {
    println(fs.file_option(linux.open_path("/")) == none);
    let file = fs.from_fd(0);
    println(io.count_option(linux.mount_id(file)) == none);
    match fs.space(file) {
        io.Err err => println(err.error.code == -38),
        fs.SpaceInfo => println(false)
    };
    println(target.arch == "x64");
} else {
    let f = fs.file_option(linux.open_path("/"))!;
    println(io.count_option(linux.mount_id(f))! > 0);
    match fs.space(f) {
        fs.SpaceInfo info => println(info.value.total > 0),
        io.Err err => println(err.error.code)
    };
    println(fs.close(f) == none);
    println(fs.file_option(linux.open_path("/proc/self")) == none);
};
let s = sem(1);
println(wait_for(s, 0), " ", wait_for(s, 1));
let worker = spawn { sleep(10); post s; 7 };
println(wait_for(s, 500), " ", join worker);
println(tui.cell_width("é写真👨‍👩‍👧‍👦"), " ", tui.cell_width("\x1b[31mA\x1b[0m"), " ", tui.cell_width("\xff"));
println(tui.clip_left("a写真", 3), " ", tui.clip_right("é写真", 3));
println(target.os == "linux" || target.os == "windows" || target.os == "web", " ",
    target.arch == "x64" || target.arch == "aarch64" || target.arch == "wasm32");
