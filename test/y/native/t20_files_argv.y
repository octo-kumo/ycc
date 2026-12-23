// scratch: the harness runs this fixture in a scratch directory (relative paths)
import fs;
import io;


// argv: the harness runs the binary with no arguments, so argc is 1.
// (argv[0] itself is the temp binary path — nondeterministic, not printed.)
let a = argv();
println(len(a));

let ok = (if let { value: _ } = (fs.write_text("ynative_t20.txt", "hello file\n")) { true } else { false });
println(ok);
let back = (if let { value: _v } = (fs.read_text("ynative_t20.txt")) { some(_v) } else { none });
println(unwrap(back));
let missing = (if let { value: _v } = (fs.read_text("ynative_no_such_file.txt")) { some(_v) } else { none });
println(is_some(missing));

let file = (if let { value: _v } = (fs.create("ynative_t20b.txt")) { some(_v) } else { none })!;
println(file.fd > 0);
fs.write_all(file, bytes("via an fd"));
fs.close(file);
let back2 = (if let { value: _v } = (fs.read_text("ynative_t20b.txt")) { some(_v) } else { none });
println(unwrap(back2));
exit(0);
