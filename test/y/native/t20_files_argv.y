// scratch: the harness runs this fixture in a scratch directory (relative paths)
import fs;
import io;

// argv: the harness runs the binary with no arguments, so argc is 1.
// (argv[0] itself is the temp binary path — nondeterministic, not printed.)
let a = argv();
println(len(a));

let ok = io.succeeded(fs.write_text("ynative_t20.txt", "hello file\n"));
println(ok);
let back = io.text_option(fs.read_text("ynative_t20.txt"));
println(unwrap(back));
let missing = io.text_option(fs.read_text("ynative_no_such_file.txt"));
println(is_some(missing));

let file = fs.file_option(fs.create("ynative_t20b.txt"))!;
println(file.fd > 0);
fs.write_all(file, bytes("via an fd"));
fs.close(file);
let back2 = io.text_option(fs.read_text("ynative_t20b.txt"));
println(unwrap(back2));
exit(0);
