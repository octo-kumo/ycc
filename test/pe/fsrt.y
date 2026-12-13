// The file round trip on Windows, end to end: create, write, read back,
// append, read again, size, open, close. Every line is compared against the
// same program's output on Linux (fsrt.expected), so this is a portable
// check rather than a Windows-only one -- and it is the half of the file path
// that works, which `fs.y` (the known gap) is not.
//
// It lives here and not in test/y/native/ because it CREATES A FILE: the native
// suite runs its binaries from the repo root, and `ytest pe-gate` runs them in a
// temp dir, which is where a program that writes belongs.
import fs;
import std.env;
import io;
print(io.succeeded(fs.write_text("pefsrt.txt", "hello round trip\n")));
print(io.text_option(fs.read_text("pefsrt.txt"))!);
print(io.succeeded(fs.append_text("pefsrt.txt", "second line\n")));
print(io.text_option(fs.read_text("pefsrt.txt"))!);
print(io.count_option(fs.size("pefsrt.txt")));
print(io.text_option(fs.read_text("pefsrt.txt"))!.length);
print(fs.exists("pefsrt.txt"));
// The directory half: mkdir must fail on an existing directory (that is what
// mkdir(2) does), unlink has to work for a file and for a directory, and
// set_mode answers success because NT has no mode bits to set.
print((fs.make_dir("pefsrt_dir") == none));
print(fs.is_dir("pefsrt_dir"));
print((fs.make_dir("pefsrt_dir") == none));
print(io.succeeded(fs.write_text("pefsrt_dir/inner.txt", "inner\n")));
print(io.text_option(fs.read_text("pefsrt_dir/inner.txt"))!);
print((fs.remove_dir("pefsrt_dir") == none));
print(fs.exists("pefsrt_dir"));
// lseek, all three whences: SET to 3, CUR back to where we are, END at the
// size, and a position past the end (legal), then one before the start
// (refused).
let file = fs.file_option(fs.open("pefsrt.txt"))!;
print(io.count_option(fs.seek(file, 3))!);
print(io.count_option(fs.seek(file, 0, fs.CURRENT))!);
print(io.count_option(fs.seek(file, 0, fs.END))!);
print(io.count_option(fs.seek(file, 1000))!);
print(io.count_option(fs.seek(file, -1)));
print(io.count_option(fs.seek(file, -12345)));
print(fs.close(file) == none);
// rename: the source is gone, the target has the content, and a source that
// does not exist fails.
print(io.succeeded(fs.write_text("pefsrt_ren.txt", "renamed\n")));
print((fs.rename("pefsrt_ren.txt", "pefsrt_ren2.txt") == none));
print(fs.exists("pefsrt_ren.txt"));
print(io.text_option(fs.read_text("pefsrt_ren2.txt"))!);
print((fs.rename("pefsrt_nope.txt", "pefsrt_x.txt") == none));
print((fs.rename("pefsrt_ren2.txt", "missing/target.txt") == none));
print((fs.remove_file("pefsrt_ren2.txt") == none));
print((fs.remove_file("pefsrt.txt") == none));
print(fs.exists("pefsrt.txt"));
// The current directory and chdir. Absolute paths differ between the targets by
// construction (Z:/... against /...), so what is compared is the SHAPE: a
// non-empty path that ends with the directory just entered, a chdir to
// something that is not there failing, and the directory not having moved when
// it did. `..` is deliberately NOT tested: NT's native API does not resolve it
// (that is user-space work), so a chdir("..") that Linux accepts fails here, and
// a fixture both targets must agree on is the wrong place to pin that down.
print(io.text_option(env.cwd())!.length > 0);
// "." and ".." are resolved by the layer, not the kernel: NT takes a relative
// name literally, so these are normalised in y_w_path.
print(fs.exists("./pefsrt_dir/inner.txt"));
print(fs.is_dir("pefsrt_dir/../pefsrt_dir"));
// list_dir: one file, so the answer does not depend on the order a directory
// happens to come back in. "." and ".." are not listed on either target.
print((fs.make_dir("pefsrt_ls") == none));
print(io.succeeded(fs.write_text("pefsrt_ls/only.txt", "x")));
let initial = io.strings_option(fs.list_dir("pefsrt_ls"))!;
print(initial.length);
print(initial[0]);
print((fs.remove_file("pefsrt_ls/only.txt") == none));
print((fs.remove_dir("pefsrt_ls") == none));
print((fs.make_dir("pefsrt_cd") == none));
print((env.chdir("pefsrt_cd") == none));
print(io.text_option(env.cwd())!.ends_with("pefsrt_cd"));
print((env.chdir("pefsrt_missing") == none));
print(io.text_option(env.cwd())!.ends_with("pefsrt_cd"));
print(io.text_option(env.cwd())!.length > 0);
// "." and ".." are resolved by the layer, not the kernel: NT takes a relative
// name literally, so these are normalised in y_w_path.
print(fs.exists("./pefsrt_dir/inner.txt"));
print(fs.is_dir("pefsrt_dir/../pefsrt_dir"));
// list_dir: one file, so the answer does not depend on the order a directory
// happens to come back in. "." and ".." are not listed on either target.
print((fs.make_dir("pefsrt_ls") == none));
print(io.succeeded(fs.write_text("pefsrt_ls/only.txt", "x")));
let ls = io.strings_option(fs.list_dir("pefsrt_ls"))!;
print(ls.length);
print(ls[0]);
print((fs.remove_file("pefsrt_ls/only.txt") == none));
print((fs.remove_dir("pefsrt_ls") == none));
