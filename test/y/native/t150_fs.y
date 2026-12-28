// scratch: the harness runs this fixture in a scratch directory (relative paths)
// std/fs.y: whole files as text or bytes, appends, paths, directories and
// fds opened with a mode string.
import fs;
import env;
import io;
let root = (if let { value: _v } = (env.cwd()) { some(_v) } else { none })!;
let p = root + "/ynative_t150.txt";
let d = root + "/ynative_t150_d";
fs.remove_all(d);
println((if let { value: _ } = (fs.write_text(p, "hello\nworld\n")) { true } else { false }));
println((if let { value: _v } = (fs.read_text(p)) { some(_v) } else { none })!);
println((if let { value: _ } = (fs.append_text(p, "more\n")) { true } else { false }));
println((if let { value: _v } = (fs.read_lines(p)) { some(_v) } else { none })!);
println((if let { value: _v } = (fs.size(p)) { some(_v) } else { none })!, " ", fs.exists(p), " ", fs.is_file(p), " ", fs.is_dir(p), " ", fs.is_dir("."));
let bb: [byte] = [0, 1, 255];
let b7: [byte] = [7];
println((if let { value: _ } = (fs.write(p + ".bin", bb, 384)) { true } else { false }), " ", (if let { value: _v } = (fs.read(p + ".bin")) { some(_v) } else { none })!);
println((if let { value: _ } = (fs.append(p + ".bin", b7)) { true } else { false }), " ", (if let { value: _v } = (fs.size(p + ".bin")) { some(_v) } else { none })!);
// directories
println((fs.make_dirs(d + "/a/b") is Ok<void>), " ", (fs.make_dirs(d + "/a/b") is Ok<void>), " ", (fs.make_dir(d + "/a") is Ok<void>));
println((if let { value: _ } = (fs.write_text(d + "/a/x.txt", "x")) { true } else { false }), " ", (if let { value: _v } = (fs.list_dir(d + "/a")) { some(_v) } else { none })!);
println((if let { value: _ } = (fs.copy(p, d + "/c.txt")) { true } else { false }), " ", (fs.rename(d + "/c.txt", d + "/e.txt") is Ok<void>), " ", (if let { value: _v } = (fs.read_text(d + "/e.txt")) { some(_v) } else { none })!.length);
println((if let { value: _v } = (fs.list_dir(d)) { some(_v) } else { none })!, " ", (fs.remove_dir(d) is Ok<void>), " ", (fs.remove_all(d) is Ok<void>), " ", fs.exists(d));
// fds
let file = (if let { value: _v } = (fs.open(p)) { some(_v) } else { none })!;
let reader = fs.reader(file);
println((if let { value: _v } = (io.read_exact(reader, 5)) { some(_v) } else { none })!, " ", (if let { value: _v } = (fs.seek(file, 0)) { some(_v) } else { none })!, " ", len((if let { value: _v } = (io.read_all(reader)) { some(_v) } else { none })!), " ", fs.close(file) is Ok<void>);
let second = (if let { value: _v } = (fs.open(p)) { some(_v) } else { none })!;
println(len((if let { value: _v } = (fs.read_all(second)) { some(_v) } else { none })!), " ", fs.close(second) is Ok<void>);
let w = (if let { value: _v } = (fs.open_append(p)) { some(_v) } else { none })!;
println((if let { value: _ } = (fs.write_all(w, bytes("end\n"))) { true } else { false }), " ", (if let { value: _ } = (io.write_all(fs.writer(w), bytes("!\n"))) { true } else { false }), " ", fs.close(w) is Ok<void>);
println((if let { value: _v } = (fs.read_lines(p)) { some(_v) } else { none })!);
println((if let { value: _v } = (fs.open(p, "x")) { some(_v) } else { none }) == none, " ", (if let { value: _v } = (fs.open(p, "q")) { some(_v) } else { none }) == none, " ", (if let { value: _v } = (fs.read_text("ynative_no_such")) { some(_v) } else { none }) == none);
println((fs.set_mode(p, 384) is Ok<void>), " ", (if let { value: _v } = (env.cwd()) { some(_v) } else { none })!.length > 0, " ", (env.chdir("/") is Ok<void>), " ", (if let { value: _v } = (env.cwd()) { some(_v) } else { none })!.ends_with("/"));
println((fs.remove_file(p) is Ok<void>), " ", (fs.remove_file(p + ".bin") is Ok<void>), " ", (fs.remove_file(p) is Ok<void>), " ", fs.exists(p));
