// scratch: mode strings, typed errors, positions, NUL bytes, standard streams.
import fs;
import io;

println(io.succeeded(io.write_all(fs.stdout(), bytes("fd 1 is stdout\n"))));
println(io.succeeded(io.write_all(fs.stdout(), [])));
println(fs.file_option(fs.open("t102_io_missing.txt")) == none);
println(fs.file_option(fs.create(".")) == none);
println(fs.file_option(fs.open(".", "rw")) == none);
println(fs.set_mode("t102_io_missing.txt", 384) == none);

let path = "ytest_t102.txt";
let file = fs.file_option(fs.open(path, "w+", 384))!;
println(file.fd > 2);
let out = fs.writer(file);
println(io.succeeded(io.write_all(out, bytes("io:"))));
let payload: [byte] = [1, 2, 3, 0, 255];
println(io.succeeded(io.write_all(out, payload)));
println(io.count_option(fs.seek(file, 0, fs.CURRENT))!, " ", io.count_option(fs.seek(file, 0))!);
let input = fs.reader(file);
println(io.bytes_option(io.read_exact(input, 3))!, " ", io.bytes_option(io.read_all(input))!, " ", io.bytes_option(io.read_all(input))!);
println(io.count_option(fs.seek(file, -2, fs.END))!, " ", io.count_option(fs.seek(file, -100)));
println(fs.close(file) == none, " ", fs.close(file) == none, " ", out.write(payload, 0, 1) == io.CLOSED);
println(io.count_option(fs.size(path))!);

// Read-only: no writing. Invalid ranges do not consume any bytes.
let ro = fs.file_option(fs.open(path))!;
println(io.succeeded(fs.write_all(ro, bytes("x"))), " ", fs.read_into(ro, payload, 0, 0), " ", fs.read_into(ro, payload, 0, -5) == io.INVALID);
println(len(io.bytes_option(fs.read_all(ro))!), " ", fs.close(ro) == none);

// Append: write-only, and every write lands at the end.
let ap = fs.file_option(fs.open_append(path))!;
println(fs.read_into(ap, payload, 0, 1) < 0, " ", io.succeeded(fs.write_all(ap, bytes("!"))));
println(io.count_option(fs.seek(ap, 0))!, " ", io.succeeded(fs.write_all(ap, bytes("?"))), " ", fs.close(ap) == none);
println(io.bytes_option(fs.read(path))!);

// r+: both ways, from the start, no truncation.
let rw = fs.file_option(fs.open_update(path))!;
println(io.succeeded(fs.write_all(rw, bytes("IO"))), " ", io.bytes_option(io.read_exact(fs.reader(rw), 1))!, " ", fs.close(rw) == none);
println(io.bytes_option(fs.read(path))![0:4], " ", io.count_option(fs.size(path))!);

// x: the file must not exist; a+ reads and appends; w truncates.
println(fs.file_option(fs.create_new(path)) == none);
let nx = path + ".new";
let x = fs.file_option(fs.open(nx, "x+"))!;
println(x.fd > 2, " ", io.succeeded(fs.write_all(x, bytes("new"))), " ", io.count_option(fs.seek(x, 0))!, " ", from_bytes(io.bytes_option(fs.read_all(x))!), " ", fs.close(x) == none);
let ar = fs.file_option(fs.open(nx, "a+"))!;
println(io.succeeded(fs.write_all(ar, bytes("er"))), " ", io.count_option(fs.seek(ar, 0))!, " ", from_bytes(io.bytes_option(fs.read_all(ar))!), " ", fs.close(ar) == none);
let wt = fs.file_option(fs.create(nx))!;
println(fs.close(wt) == none, " ", io.count_option(fs.size(nx))!);
println(fs.remove_file(path) == none, " ", fs.remove_file(nx) == none);
