// scratch: mode strings, typed errors, positions, NUL bytes, standard streams.
import fs;
import io;


println((if let { value: _ } = (io.write_all(fs.stdout(), bytes("fd 1 is stdout\n"))) { true } else { false }));
println((if let { value: _ } = (io.write_all(fs.stdout(), [])) { true } else { false }));
println((if let { value: _v } = (fs.open("t102_io_missing.txt")) { some(_v) } else { none }) == none);
println((if let { value: _v } = (fs.create(".")) { some(_v) } else { none }) == none);
println((if let { value: _v } = (fs.open(".", "rw")) { some(_v) } else { none }) == none);
println(fs.set_mode("t102_io_missing.txt", 384) is Ok<void>);

let path = "ytest_t102.txt";
let file = (if let { value: _v } = (fs.open(path, "w+", 384)) { some(_v) } else { none })!;
println(file.fd > 2);
let out = fs.writer(file);
println((if let { value: _ } = (io.write_all(out, bytes("io:"))) { true } else { false }));
let payload: [byte] = [1, 2, 3, 0, 255];
println((if let { value: _ } = (io.write_all(out, payload)) { true } else { false }));
println((if let { value: _v } = (fs.seek(file, 0, fs.CURRENT)) { some(_v) } else { none })!, " ", (if let { value: _v } = (fs.seek(file, 0)) { some(_v) } else { none })!);
let input = fs.reader(file);
println((if let { value: _v } = (io.read_exact(input, 3)) { some(_v) } else { none })!, " ", (if let { value: _v } = (io.read_all(input)) { some(_v) } else { none })!, " ", (if let { value: _v } = (io.read_all(input)) { some(_v) } else { none })!);
println((if let { value: _v } = (fs.seek(file, -2, fs.END)) { some(_v) } else { none })!, " ", (if let { value: _v } = (fs.seek(file, -100)) { some(_v) } else { none }));
println(fs.close(file) is Ok<void>, " ", fs.close(file) is Ok<void>, " ", out.write(payload, 0, 1) == io.CLOSED);
println((if let { value: _v } = (fs.size(path)) { some(_v) } else { none })!);

// Read-only: no writing. Invalid ranges do not consume any bytes.
let ro = (if let { value: _v } = (fs.open(path)) { some(_v) } else { none })!;
println((if let { value: _ } = (fs.write_all(ro, bytes("x"))) { true } else { false }), " ", fs.read_into(ro, payload, 0, 0), " ", fs.read_into(ro, payload, 0, -5) == io.INVALID);
println(len((if let { value: _v } = (fs.read_all(ro)) { some(_v) } else { none })!), " ", fs.close(ro) is Ok<void>);

// Append: write-only, and every write lands at the end.
let ap = (if let { value: _v } = (fs.open_append(path)) { some(_v) } else { none })!;
println(fs.read_into(ap, payload, 0, 1) < 0, " ", (if let { value: _ } = (fs.write_all(ap, bytes("!"))) { true } else { false }));
println((if let { value: _v } = (fs.seek(ap, 0)) { some(_v) } else { none })!, " ", (if let { value: _ } = (fs.write_all(ap, bytes("?"))) { true } else { false }), " ", fs.close(ap) is Ok<void>);
println((if let { value: _v } = (fs.read(path)) { some(_v) } else { none })!);

// r+: both ways, from the start, no truncation.
let rw = (if let { value: _v } = (fs.open_update(path)) { some(_v) } else { none })!;
println((if let { value: _ } = (fs.write_all(rw, bytes("IO"))) { true } else { false }), " ", (if let { value: _v } = (io.read_exact(fs.reader(rw), 1)) { some(_v) } else { none })!, " ", fs.close(rw) is Ok<void>);
println((if let { value: _v } = (fs.read(path)) { some(_v) } else { none })![0:4], " ", (if let { value: _v } = (fs.size(path)) { some(_v) } else { none })!);

// x: the file must not exist; a+ reads and appends; w truncates.
println((if let { value: _v } = (fs.create_new(path)) { some(_v) } else { none }) == none);
let nx = path + ".new";
let x = (if let { value: _v } = (fs.open(nx, "x+")) { some(_v) } else { none })!;
println(x.fd > 2, " ", (if let { value: _ } = (fs.write_all(x, bytes("new"))) { true } else { false }), " ", (if let { value: _v } = (fs.seek(x, 0)) { some(_v) } else { none })!, " ", from_bytes((if let { value: _v } = (fs.read_all(x)) { some(_v) } else { none })!), " ", fs.close(x) is Ok<void>);
let ar = (if let { value: _v } = (fs.open(nx, "a+")) { some(_v) } else { none })!;
println((if let { value: _ } = (fs.write_all(ar, bytes("er"))) { true } else { false }), " ", (if let { value: _v } = (fs.seek(ar, 0)) { some(_v) } else { none })!, " ", from_bytes((if let { value: _v } = (fs.read_all(ar)) { some(_v) } else { none })!), " ", fs.close(ar) is Ok<void>);
let wt = (if let { value: _v } = (fs.create(nx)) { some(_v) } else { none })!;
println(fs.close(wt) is Ok<void>, " ", (if let { value: _v } = (fs.size(nx)) { some(_v) } else { none })!);
println(fs.remove_file(path) is Ok<void>, " ", fs.remove_file(nx) is Ok<void>);
