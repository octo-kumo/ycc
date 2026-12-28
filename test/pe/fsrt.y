// scratch
// File and directory operations must give the same results on Windows and Linux.
import std.fs;
import std.env;
import std.io;

def check_seeks(path: str) -> Result<void, io.Error> {
    let file = try fs.open(path);
    defer { println(file.close() is Ok<void>); };
    println(try file.seek(3));
    println(try file.seek(0, fs.CURRENT));
    println(try file.seek(0, fs.END));
    println(try file.seek(1000));
    // Seeking past the end is legal, but seeking before the start is not.
    for offset in [-1, -12345] {
        match file.seek(offset) {
            { value } => println(value),
            { error: _ } => println("none")
        };
    };
};

// The same paths resolve differently after chdir. NT needs "." and ".."
// normalized before the kernel sees the name.
def check_relative_paths() -> Result<void, io.Error> {
    println((try env.cwd()).length > 0);
    println(fs.exists("./pefsrt_dir/inner.txt"));
    println(fs.is_dir("pefsrt_dir/../pefsrt_dir"));
    println(fs.make_dir("pefsrt_ls") is Ok<void>);
    println(try fs.write_text("pefsrt_ls/only.txt", "x") == 1);
    let names = try fs.list_dir("pefsrt_ls");
    println(names.length);
    println(names[0]);
    println(fs.remove_file("pefsrt_ls/only.txt") is Ok<void>);
    println(fs.remove_dir("pefsrt_ls") is Ok<void>);
};

try {
    let path = "pefsrt.txt";
    let first = "hello round trip\n";
    let second = "second line\n";
    println(try fs.write_text(path, first) == len(first));
    println(try fs.read_text(path, 1024));
    println(try fs.append_text(path, second) == len(second));
    println(try fs.read_text(path, 1024));
    println(try fs.size(path));
    println((try fs.read_text(path, 1024)).length);
    println(fs.exists(path));

    // Recreating an existing directory and removing a nonempty one both fail.
    println(fs.make_dir("pefsrt_dir") is Ok<void>);
    println(fs.is_dir("pefsrt_dir"));
    println(fs.make_dir("pefsrt_dir") is Ok<void>);
    println(try fs.write_text("pefsrt_dir/inner.txt", "inner\n") == 6);
    println(try fs.read_text("pefsrt_dir/inner.txt", 1024));
    println(fs.remove_dir("pefsrt_dir") is Ok<void>);
    println(fs.exists("pefsrt_dir"));
    try check_seeks(path);

    println(try fs.write_text("pefsrt_ren.txt", "renamed\n") == 8);
    println(fs.rename("pefsrt_ren.txt", "pefsrt_ren2.txt") is Ok<void>);
    println(fs.exists("pefsrt_ren.txt"));
    println(try fs.read_text("pefsrt_ren2.txt", 1024));
    println(fs.rename("pefsrt_nope.txt", "pefsrt_x.txt") is Ok<void>);
    println(fs.rename("pefsrt_ren2.txt", "missing/target.txt") is Ok<void>);
    println(fs.remove_file("pefsrt_ren2.txt") is Ok<void>);
    println(fs.remove_file(path) is Ok<void>);
    println(fs.exists(path));

    try check_relative_paths();
    println(fs.make_dir("pefsrt_cd") is Ok<void>);
    println(env.chdir("pefsrt_cd") is Ok<void>);
    println((try env.cwd()).ends_with("pefsrt_cd"));
    println(env.chdir("pefsrt_missing") is Ok<void>);
    println((try env.cwd()).ends_with("pefsrt_cd"));
    try check_relative_paths();
} catch {
    io.Error err => { eprintln(err.operation, " ", err.code); exit(1); }
};
