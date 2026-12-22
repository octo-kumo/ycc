// scratch: the harness runs this fixture in a scratch directory (relative paths)
import fs;
import io;

// A directory is not an empty file. Each whole-file reader should report
// an error, even if the target permits opening directories as files.

let dir = ".";
let base = "ytest_t167";
println("is_dir ", fs.is_dir(dir), " exists ", fs.exists(dir), " is_file ", fs.is_file(dir));
println("read_text none ", io.text_option(fs.read_text(dir)) == none);
println("read none ", io.bytes_option(fs.read(dir)) == none);
println("read_lines none ", io.strings_option(fs.read_lines(dir)) == none);
println("missing none ", io.text_option(fs.read_text("/no/such/path/at/all")) == none);
println("list_dir ", io.strings_option(fs.list_dir(dir)) != none);

// A real file still reads, empty or not: the guard is about directories.
let path = base + ".txt";
println("write ", io.succeeded(fs.write_text(path, "one\ntwo\n")));
println("read ", io.text_option(fs.read_text(path))!);
println("lines ", io.strings_option(fs.read_lines(path))!.length);
let invalid = path + "\x00suffix";
println("nul ", fs.remove_file(invalid) != none, " ", fs.exists(path), " ", fs.exists(invalid));
let empty = base + "_empty.txt";
println("empty ", io.succeeded(fs.write_text(empty, "")), " ", io.text_option(fs.read_text(empty))! == "");
println("make_dir ", (fs.make_dir(base + "_dir") == none));
println("read the new dir none ", io.text_option(fs.read_text(base + "_dir")) == none);
println("rmdir ", (fs.remove_dir(base + "_dir") == none));
println("remove ", (fs.remove_file(path) == none));
println("remove ", (fs.remove_file(empty) == none));