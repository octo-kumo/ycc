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
print("w=" + io.succeeded(fs.write_text(p, "one\n")) as str);
print("r=" + io.text_option(fs.read_text(p)) as str);
print("a=" + io.succeeded(fs.append_text(p, "two\n")) as str);
print("r2=" + io.text_option(fs.read_text(p)) as str);
print("exists=" + fs.exists(p) as str);
print("file=" + fs.is_file(p) as str);
print("dir=" + fs.is_dir(p) as str);
let sz = io.count_option(fs.size(p));
if (sz == none) { print("size=none"); } else { print("size=" + sz! as str); };
let opened = fs.file_option(fs.open(p));
print("opened=" + (opened != none) as str);
if let some(file) = opened {
    print("seek=" + io.count_option(fs.seek(file, 0))! as str);
    print("close=" + (fs.close(file) == none) as str);
};
print("missing=" + fs.exists("peg_nope.txt") as str);

// list_dir: y_os_list's NUL-separated names, with "." and ".." already gone
// (the two kernels' own record shapes -- dirent64 and
// FILE_DIRECTORY_INFORMATION -- never reach here)
let ls = io.strings_option(fs.list_dir("."));
if (ls == none) { print("list=none"); } else {
    print("listed=" + has_name(ls!, "peg_fs.txt") as str);
    print("nodots=" + (!has_name(ls!, ".") && !has_name(ls!, "..")) as str);
};
print("listmissing=" + (io.strings_option(fs.list_dir("peg_nope_dir")) == none) as str);

// directories: make_dir, make_dirs, remove_dir -- and the EEXIST answer
// (mkdir twice is false the second time, which is what mkdirat(2) says and
// what fs.make_dirs depends on)
print("mkdir=" + (fs.make_dir("peg_dir") == none) as str);
print("isdir=" + fs.is_dir("peg_dir") as str);
print("mkdir2=" + (fs.make_dir("peg_dir") == none) as str);
print("mkdeep=" + (fs.make_dirs("peg_d/a/b") == none) as str);
print("deepdir=" + fs.is_dir("peg_d/a/b") as str);
// a ".." COMPONENT in the middle of a relative path: y_w_path resolves it
// component by component, because NT has no dot components at all
print("dotdot=" + fs.exists("peg_d/a/../a/b") as str);
print("rmdir=" + (fs.remove_dir("peg_dir") == none) as str);
print("dirgone=" + fs.exists("peg_dir") as str);

// and the file goes away
print("rmfile=" + (fs.remove_file(p) == none) as str);
print("gone=" + fs.exists(p) as str);

// rename, cwd and chdir. The cwd's TEXT differs between the two hosts
// ("/tmp/..." vs "Z:\..."), so only platform-neutral facts are printed: that
// cwd is non-empty, and that a chdir is visible to a later relative path.
print("wf2=" + io.succeeded(fs.write_text("peg_a.txt", "r")) as str);
print("ren=" + (fs.rename("peg_a.txt", "peg_b.txt") == none) as str);
print("went=" + fs.exists("peg_a.txt") as str);
print("arrived=" + fs.exists("peg_b.txt") as str);
let c0 = io.text_option(env.cwd())!;
print("cwd_nonempty=" + (len(c0) > 0) as str);
print("mkd=" + (fs.make_dir("pegcwd") == none) as str);
print("chdir=" + (env.chdir("pegcwd") == none) as str);
print("incwd=" + io.text_option(env.cwd())!.ends_with("pegcwd") as str);
print("dot=" + (env.chdir(".") == none) as str);
print("up=" + (env.chdir("..") == none) as str);
print("back=" + io.text_option(env.cwd())!.ends_with("pegcwd") as str);
print("rmb=" + (fs.remove_file("peg_b.txt") == none) as str);

// set_mode, through write_bytes: a mode WITH the owner-write bit (0o600 = 384)
// must leave the file deletable -- that is y_os_set_mode's normal path, the one
// fs.write_file(p, s, mode) takes. The READONLY direction it also implements
// is NOT asserted here: Wine refuses FILE_WRITE_ATTRIBUTES on a file that
// already carries READONLY, so it could not be cleared again there (Windows
// allows it -- see wsys.s).
let b3: [byte] = [1, 2, 3];
print("wbmode=" + io.succeeded(fs.write("peg_mode.bin", b3, 384)) as str);
print("modesize=" + io.count_option(fs.size("peg_mode.bin"))! as str);
print("moderm=" + (fs.remove_file("peg_mode.bin") == none) as str);
print("rmd=" + (fs.remove_dir("pegcwd") == none) as str);
print("dgone=" + fs.exists("pegcwd") as str);
