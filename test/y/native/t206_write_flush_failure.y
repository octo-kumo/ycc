// scratch: the harness runs this fixture in a scratch directory (relative paths)
// A write that fails at the flush, not at the write. /dev/full accepts the
// bytes and fails when they are flushed, so the return that says whether
// they landed is the one from the close -- the Y twin writes with write(2),
// which fails on the spot, and the C twin buffers, so it has to read
// fclose's return. It did not, and `cycc -o /dev/full` exited 0.
import fs;
import io;

// the std function itself, both writers
println(io.succeeded(fs.write_text("/dev/full", "hello\n")));
println(io.succeeded(fs.write("/dev/full", b"hello")));

// and the ordinary case, so the check is not simply refusing everything
let p = "ynative_t206.txt";
println(io.succeeded(fs.write_text(p, "hello\n")), " ", io.text_option(fs.read_text(p))!);
println(io.succeeded(fs.write(p + ".bin", b"\x00\x01")), " ", io.bytes_option(fs.read(p + ".bin"))!);
println((fs.remove_file(p) == none), " ", (fs.remove_file(p + ".bin") == none));