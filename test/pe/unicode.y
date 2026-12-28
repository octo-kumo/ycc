// scratch
// Non-ASCII names on Windows: a path is UTF-8 in the program and UTF-16 in the
// file system, so a name outside ASCII (two, three and four bytes in UTF-8, the
// last a surrogate pair in UTF-16) has to make the round trip through create,
// list, read, chdir, cwd and remove. Its output is the same on a system that is
// UTF-8 throughout (a PE is compared with unicode.expected, an ELF with the same).
import std.fs;
import std.env;
import std.io;

try {
    let dir = "dir_é_日本";
    let name = "𝄞_ü.txt";
    let path = dir + "/" + name;
    let renamed = dir + "/ß.txt";
    println(fs.make_dir(dir) is Ok<void>);
    println(try fs.write_text(path, "tune\n") == 5);
    println(try fs.list_dir(dir));
    println(try fs.read_text(path, 1024));
    println(fs.exists(path), " ", fs.is_dir(dir), " ", try fs.size(path));
    println(env.chdir(dir) is Ok<void>);
    println((try env.cwd()).ends_with(dir));
    println(try fs.read_text(name, 1024));
    println(env.chdir("..") is Ok<void>);
    println(fs.rename(path, renamed) is Ok<void>);
    println(try fs.list_dir(dir));
    println(fs.remove_file(renamed) is Ok<void>);
    println(fs.remove_dir(dir) is Ok<void>);
    println(fs.exists(dir));
} catch {
    io.Error err => { eprintln(err.operation, " ", err.code); exit(1); }
};
