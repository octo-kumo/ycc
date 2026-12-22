// scratch: the harness runs this fixture in a scratch directory (relative paths)
// std/fs.y: whole files as text or bytes, appends, paths, directories and
// fds opened with a mode string.
import fs;
import env;
import io;
let root = io.text_option(env.cwd())!;
let p = root + "/ynative_t150.txt";
let d = root + "/ynative_t150_d";
fs.remove_all(d);
println(io.succeeded(fs.write_text(p, "hello\nworld\n")));
println(io.text_option(fs.read_text(p))!);
println(io.succeeded(fs.append_text(p, "more\n")));
println(io.strings_option(fs.read_lines(p))!);
println(io.count_option(fs.size(p))!, " ", fs.exists(p), " ", fs.is_file(p), " ", fs.is_dir(p), " ", fs.is_dir("."));
let bb: [byte] = [0, 1, 255];
let b7: [byte] = [7];
println(io.succeeded(fs.write(p + ".bin", bb, 384)), " ", io.bytes_option(fs.read(p + ".bin"))!);
println(io.succeeded(fs.append(p + ".bin", b7)), " ", io.count_option(fs.size(p + ".bin"))!);
// directories
println((fs.make_dirs(d + "/a/b") == none), " ", (fs.make_dirs(d + "/a/b") == none), " ", (fs.make_dir(d + "/a") == none));
println(io.succeeded(fs.write_text(d + "/a/x.txt", "x")), " ", io.strings_option(fs.list_dir(d + "/a"))!);
println(io.succeeded(fs.copy(p, d + "/c.txt")), " ", (fs.rename(d + "/c.txt", d + "/e.txt") == none), " ", io.text_option(fs.read_text(d + "/e.txt"))!.length);
println(io.strings_option(fs.list_dir(d))!, " ", (fs.remove_dir(d) == none), " ", (fs.remove_all(d) == none), " ", fs.exists(d));
// fds
let file = fs.file_option(fs.open(p))!;
let reader = fs.reader(file);
println(io.bytes_option(io.read_exact(reader, 5))!, " ", io.count_option(fs.seek(file, 0))!, " ", len(io.bytes_option(io.read_all(reader))!), " ", fs.close(file) == none);
let second = fs.file_option(fs.open(p))!;
println(len(io.bytes_option(fs.read_all(second))!), " ", fs.close(second) == none);
let w = fs.file_option(fs.open_append(p))!;
println(io.succeeded(fs.write_all(w, bytes("end\n"))), " ", io.succeeded(io.write_all(fs.writer(w), bytes("!\n"))), " ", fs.close(w) == none);
println(io.strings_option(fs.read_lines(p))!);
println(fs.file_option(fs.open(p, "x")) == none, " ", fs.file_option(fs.open(p, "q")) == none, " ", io.text_option(fs.read_text("ynative_no_such")) == none);
println((fs.set_mode(p, 384) == none), " ", io.text_option(env.cwd())!.length > 0, " ", (env.chdir("/") == none), " ", io.text_option(env.cwd())!.ends_with("/"));
println((fs.remove_file(p) == none), " ", (fs.remove_file(p + ".bin") == none), " ", (fs.remove_file(p) == none), " ", fs.exists(p));
