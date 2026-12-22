// scratch: the harness runs this fixture in a scratch directory (relative paths)
// A file written through an fd (std/fs.y): the harness checks its bytes
// (t10_filewrite.file). The path is relative: the harness runs this fixture in
// a scratch directory.
import fs;
let file = fs.file_option(fs.create("ynative_test.txt"))!;
println(file.fd > 2);
fs.write_all(file, bytes("hello "));
fs.write_all(file, bytes("native\n"));
fs.close(file);
