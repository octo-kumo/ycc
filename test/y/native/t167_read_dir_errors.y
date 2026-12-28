// scratch: the harness runs this fixture in a scratch directory (relative paths)
import fs;
import io;


// A directory is not an empty file. Each whole-file reader should report
// an error, even if the target permits opening directories as files.

let dir = ".";
let base = "ytest_t167";
println("is_dir ", fs.is_dir(dir), " exists ", fs.exists(dir), " is_file ", fs.is_file(dir));
println("read_text none ", (if let { value: _v } = (fs.read_text(dir)) { some(_v) } else { none }) == none);
println("read none ", (if let { value: _v } = (fs.read(dir)) { some(_v) } else { none }) == none);
println("read_lines none ", (if let { value: _v } = (fs.read_lines(dir)) { some(_v) } else { none }) == none);
println("missing none ", (if let { value: _v } = (fs.read_text("/no/such/path/at/all")) { some(_v) } else { none }) == none);
println("list_dir ", (if let { value: _v } = (fs.list_dir(dir)) { some(_v) } else { none }) != none);

// A real file still reads, empty or not: the guard is about directories.
let path = base + ".txt";
println("write ", (if let { value: _ } = (fs.write_text(path, "one\ntwo\n")) { true } else { false }));
println("read ", (if let { value: _v } = (fs.read_text(path)) { some(_v) } else { none })!);
println("lines ", (if let { value: _v } = (fs.read_lines(path)) { some(_v) } else { none })!.length);
let invalid = path + "\x00suffix";
println("nul ", !(fs.remove_file(invalid) is Ok<void>), " ", fs.exists(path), " ", fs.exists(invalid));
let empty = base + "_empty.txt";
println("empty ", (if let { value: _ } = (fs.write_text(empty, "")) { true } else { false }), " ", (if let { value: _v } = (fs.read_text(empty)) { some(_v) } else { none })! == "");
println("make_dir ", (fs.make_dir(base + "_dir") is Ok<void>));
println("read the new dir none ", (if let { value: _v } = (fs.read_text(base + "_dir")) { some(_v) } else { none }) == none);
println("rmdir ", (fs.remove_dir(base + "_dir") is Ok<void>));
println("remove ", (fs.remove_file(path) is Ok<void>));
println("remove ", (fs.remove_file(empty) is Ok<void>));