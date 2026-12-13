// The Windows file path, end to end, in a program `ytest pe-gate` compiles and runs
// under wine: open/read/write/append/seek/close and the stat half
// (exists/is_file/is_dir/file_size), with RELATIVE paths -- which is what the
// PEB's CurrentDirectory resolution exists for, and what no fixture could do
// before it. Every line must match fs.expected, which is the same program's
// output on Linux, so this is also a portable-path check rather than a
// Windows-only one.
//
// The fd itself is not printed (it is a handle number on one target and a
// descriptor on the other); whether it is usable is.
import fs;
import std.env;
import io;

// A name test, because [str] has no contains().
def has_name(xs: [str], v: str) -> bool {
    let f = false;
    foreach (x in xs) { if (x == v) { f = true; }; };
    f
};

let p = "peg_fs.txt";
print("w=" + tostring(io.succeeded(fs.write_text(p, "one\n"))));
print("r=" + tostring(io.text_option(fs.read_text(p))));
print("a=" + tostring(io.succeeded(fs.append_text(p, "two\n"))));
print("r2=" + tostring(io.text_option(fs.read_text(p))));
print("exists=" + tostring(fs.exists(p)));
print("file=" + tostring(fs.is_file(p)));
print("dir=" + tostring(fs.is_dir(p)));
let sz = io.count_option(fs.size(p));
if (sz == none) { print("size=none"); } else { print("size=" + tostring(sz!)); };
let opened = fs.file_option(fs.open(p));
print("opened=" + tostring(opened != none));
if let some(file) = opened {
    print("seek=" + tostring(io.count_option(fs.seek(file, 0))!));
    print("close=" + tostring(fs.close(file) == none));
};
print("missing=" + tostring(fs.exists("peg_nope.txt")));

// list_dir: y_os_list's NUL-separated names, with "." and ".." already gone
// (the two kernels' own record shapes -- dirent64 and
// FILE_DIRECTORY_INFORMATION -- never reach here)
let ls = io.strings_option(fs.list_dir("."));
if (ls == none) { print("list=none"); } else {
    print("listed=" + tostring(has_name(ls!, "peg_fs.txt")));
    print("nodots=" + tostring(!has_name(ls!, ".") && !has_name(ls!, "..")));
};
print("listmissing=" + tostring(io.strings_option(fs.list_dir("peg_nope_dir")) == none));

// directories: make_dir, make_dirs, remove_dir -- and the EEXIST answer
// (mkdir twice is false the second time, which is what mkdirat(2) says and
// what fs.make_dirs depends on)
print("mkdir=" + tostring((fs.make_dir("peg_dir") == none)));
print("isdir=" + tostring(fs.is_dir("peg_dir")));
print("mkdir2=" + tostring((fs.make_dir("peg_dir") == none)));
print("mkdeep=" + tostring((fs.make_dirs("peg_d/a/b") == none)));
print("deepdir=" + tostring(fs.is_dir("peg_d/a/b")));
// a ".." COMPONENT in the middle of a relative path: y_w_path resolves it
// component by component, because NT has no dot components at all
print("dotdot=" + tostring(fs.exists("peg_d/a/../a/b")));
print("rmdir=" + tostring((fs.remove_dir("peg_dir") == none)));
print("dirgone=" + tostring(fs.exists("peg_dir")));

// and the file goes away
print("rmfile=" + tostring((fs.remove_file(p) == none)));
print("gone=" + tostring(fs.exists(p)));

// rename, cwd and chdir. The cwd's TEXT differs between the two hosts
// ("/tmp/..." vs "Z:\..."), so only platform-neutral facts are printed: that
// cwd is non-empty, and that a chdir is visible to a later relative path.
print("wf2=" + tostring(io.succeeded(fs.write_text("peg_a.txt", "r"))));
print("ren=" + tostring((fs.rename("peg_a.txt", "peg_b.txt") == none)));
print("went=" + tostring(fs.exists("peg_a.txt")));
print("arrived=" + tostring(fs.exists("peg_b.txt")));
let c0 = io.text_option(env.cwd())!;
print("cwd_nonempty=" + tostring(len(c0) > 0));
print("mkd=" + tostring((fs.make_dir("pegcwd") == none)));
print("chdir=" + tostring((env.chdir("pegcwd") == none)));
print("incwd=" + tostring(io.text_option(env.cwd())!.ends_with("pegcwd")));
print("dot=" + tostring((env.chdir(".") == none)));
print("up=" + tostring((env.chdir("..") == none)));
print("back=" + tostring(io.text_option(env.cwd())!.ends_with("pegcwd")));
print("rmb=" + tostring((fs.remove_file("peg_b.txt") == none)));

// set_mode, through write_bytes: a mode WITH the owner-write bit (0o600 = 384)
// must leave the file deletable -- that is y_os_set_mode's normal path, the one
// fs.write_file(p, s, mode) takes. The READONLY direction it also implements
// is NOT asserted here: Wine refuses FILE_WRITE_ATTRIBUTES on a file that
// already carries READONLY, so it could not be cleared again there (Windows
// allows it -- see wsys.s).
let b3: [byte] = [1, 2, 3];
print("wbmode=" + tostring(io.succeeded(fs.write("peg_mode.bin", b3, 384))));
print("modesize=" + tostring(io.count_option(fs.size("peg_mode.bin"))!));
print("moderm=" + tostring((fs.remove_file("peg_mode.bin") == none)));
print("rmd=" + tostring((fs.remove_dir("pegcwd") == none)));
print("dgone=" + tostring(fs.exists("pegcwd")));
