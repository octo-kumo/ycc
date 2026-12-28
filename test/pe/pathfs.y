// scratch
// Exercise Windows relative path resolution and compare platform-neutral
// facts rather than absolute directories or OS handle numbers.
import std.fs;
import std.env;
import std.io;

def check_open(path: str) -> Result<void, io.Error> {
    let file = try fs.open(path);
    defer { println("close=", file.close() is Ok<void>); };
    println("opened=", file.fd >= 0);
    println("seek=", try file.seek(0));
};

try {
    let p = "peg_fs.txt";
    println("w=", try fs.write_text(p, "one\n") == 4);
    println("r=", try fs.read_text(p, 1024));
    println("a=", try fs.append_text(p, "two\n") == 4);
    println("r2=", try fs.read_text(p, 1024));
    println("exists=", fs.exists(p));
    println("file=", fs.is_file(p));
    println("dir=", fs.is_dir(p));
    println("size=", try fs.size(p));
    try check_open(p);
    println("missing=", fs.exists("peg_nope.txt"));

    // Neither kernel's directory records should expose "." or ".." here.
    let names = try fs.list_dir(".");
    println("listed=", p in names);
    println("nodots=", !("." in names) && !(".." in names));
    println("listmissing=", if let { error: _ } = fs.list_dir("peg_nope_dir") { true } else { false });

    // make_dir must report EEXIST, while make_dirs creates missing parents.
    println("mkdir=", fs.make_dir("peg_dir") is Ok<void>);
    println("isdir=", fs.is_dir("peg_dir"));
    println("mkdir2=", fs.make_dir("peg_dir") is Ok<void>);
    println("mkdeep=", fs.make_dirs("peg_d/a/b") is Ok<void>);
    println("deepdir=", fs.is_dir("peg_d/a/b"));
    println("dotdot=", fs.exists("peg_d/a/../a/b"));
    println("rmdir=", fs.remove_dir("peg_dir") is Ok<void>);
    println("dirgone=", fs.exists("peg_dir"));
    println("rmfile=", fs.remove_file(p) is Ok<void>);
    println("gone=", fs.exists(p));

    println("wf2=", try fs.write_text("peg_a.txt", "r") == 1);
    println("ren=", fs.rename("peg_a.txt", "peg_b.txt") is Ok<void>);
    println("went=", fs.exists("peg_a.txt"));
    println("arrived=", fs.exists("peg_b.txt"));
    println("cwd_nonempty=", (try env.cwd()).length > 0);
    println("mkd=", fs.make_dir("pegcwd") is Ok<void>);
    println("chdir=", env.chdir("pegcwd") is Ok<void>);
    println("incwd=", (try env.cwd()).ends_with("pegcwd"));
    println("dot=", env.chdir(".") is Ok<void>);
    println("up=", env.chdir("..") is Ok<void>);
    println("back=", (try env.cwd()).ends_with("pegcwd"));
    println("rmb=", fs.remove_file("peg_b.txt") is Ok<void>);

    // A mode with the owner-write bit set must leave the file deletable.
    let data: [byte] = [1, 2, 3];
    println("wbmode=", try fs.write("peg_mode.bin", data, 0o600) == len(data));
    println("modesize=", try fs.size("peg_mode.bin"));
    println("moderm=", fs.remove_file("peg_mode.bin") is Ok<void>);
    println("rmd=", fs.remove_dir("pegcwd") is Ok<void>);
    println("dgone=", fs.exists("pegcwd"));
} catch {
    io.Error err => { eprintln(err.operation, " ", err.code); exit(1); }
};
