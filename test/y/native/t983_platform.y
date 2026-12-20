import std.fs;
import std.io;
import std.linux;
import std.tui;
if (target.os == "windows") {
    print(fs.file_option(linux.open_path("/")) == none);
    let file = fs.from_fd(0);
    print(io.count_option(linux.mount_id(file)) == none);
    match fs.space(file) {
        io.Err err => print(err.error.code == -38),
        fs.SpaceInfo => print(false)
    };
    print(target.arch == "x64");
} else {
    let f = fs.file_option(linux.open_path("/"))!;
    print(io.count_option(linux.mount_id(f))! > 0);
    match fs.space(f) {
        fs.SpaceInfo info => print(info.value.total > 0),
        io.Err err => print(err.error.code)
    };
    print(fs.close(f) == none);
    print(fs.file_option(linux.open_path("/proc/self")) == none);
};
let s = sem(1);
print(wait_for(s, 0), " ", wait_for(s, 1));
let worker = spawn { sleep(10); post s; 7 };
print(wait_for(s, 500), " ", join worker);
print(tui.cell_width("é写真👨‍👩‍👧‍👦"), " ", tui.cell_width("\x1b[31mA\x1b[0m"), " ", tui.cell_width("\xff"));
print(tui.clip_left("a写真", 3), " ", tui.clip_right("é写真", 3));
print(target.os == "linux" || target.os == "windows", " ", target.arch == "x64" || target.arch == "aarch64");
