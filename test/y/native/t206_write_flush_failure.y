// scratch: the harness runs this fixture in a scratch directory (relative paths)
// A write that fails at the flush, not at the write. /dev/full accepts the
// bytes and fails when they are flushed, so the return that says whether
// they landed is the one from the close -- the Y twin writes with write(2),
// which fails on the spot, and the C twin buffers, so it has to read
// fclose's return. It did not, and `cycc -o /dev/full` exited 0.
import fs;
import io;


// the std function itself, both writers
println((if let { value: _ } = (fs.write_text("/dev/full", "hello\n")) { true } else { false }));
println((if let { value: _ } = (fs.write("/dev/full", b"hello")) { true } else { false }));

// and the ordinary case, so the check is not simply refusing everything
let p = "ynative_t206.txt";
println((if let { value: _ } = (fs.write_text(p, "hello\n")) { true } else { false }), " ", (if let { value: _v } = (fs.read_text(p)) { some(_v) } else { none })!);
println((if let { value: _ } = (fs.write(p + ".bin", b"\x00\x01")) { true } else { false }), " ", (if let { value: _v } = (fs.read(p + ".bin")) { some(_v) } else { none })!);
println((fs.remove_file(p) is Ok<void>), " ", (fs.remove_file(p + ".bin") is Ok<void>));