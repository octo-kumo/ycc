// scratch: the harness runs this fixture in a scratch directory (relative paths)
import fs;
import io;

// A directory is not an empty file. Each whole-file reader should report
// an error, even if the target permits opening directories as files.

let dir = ".";
let base = "ytest_t167";
print("is_dir ", fs.is_dir(dir), " exists ", fs.exists(dir), " is_file ", fs.is_file(dir));
print("read_text none ", io.text_option(fs.read_text(dir)) == none);
print("read none ", io.bytes_option(fs.read(dir)) == none);
print("read_lines none ", io.strings_option(fs.read_lines(dir)) == none);
print("missing none ", io.text_option(fs.read_text("/no/such/path/at/all")) == none);
print("list_dir ", io.strings_option(fs.list_dir(dir)) != none);

// A real file still reads, empty or not: the guard is about directories.
let path = base + ".txt";
print("write ", io.succeeded(fs.write_text(path, "one\ntwo\n")));
print("read ", io.text_option(fs.read_text(path))!);
print("lines ", io.strings_option(fs.read_lines(path))!.length);
let invalid = path + "\x00suffix";
print("nul ", fs.remove_file(invalid) != none, " ", fs.exists(path), " ", fs.exists(invalid));
let empty = base + "_empty.txt";
print("empty ", io.succeeded(fs.write_text(empty, "")), " ", io.text_option(fs.read_text(empty))! == "");
print("make_dir ", (fs.make_dir(base + "_dir") == none));
print("read the new dir none ", io.text_option(fs.read_text(base + "_dir")) == none);
print("rmdir ", (fs.remove_dir(base + "_dir") == none));
print("remove ", (fs.remove_file(path) == none));
print("remove ", (fs.remove_file(empty) == none));