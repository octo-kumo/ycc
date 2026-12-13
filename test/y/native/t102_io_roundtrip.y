// scratch: mode strings, typed errors, positions, NUL bytes, standard streams.
import fs;
import io;

print(io.succeeded(io.write_all(fs.stdout(), bytes("fd 1 is stdout\n"))));
print(io.succeeded(io.write_all(fs.stdout(), [])));
print(fs.file_option(fs.open("t102_io_missing.txt")) == none);
print(fs.file_option(fs.create(".")) == none);
print(fs.file_option(fs.open(".", "rw")) == none);
print(fs.set_mode("t102_io_missing.txt", 384) == none);

let path = "ytest_t102.txt";
let file = fs.file_option(fs.open(path, "w+", 384))!;
print(file.fd > 2);
let out = fs.writer(file);
print(io.succeeded(io.write_all(out, bytes("io:"))));
let payload: [byte] = [1, 2, 3, 0, 255];
print(io.succeeded(io.write_all(out, payload)));
print(io.count_option(fs.seek(file, 0, fs.CURRENT))!, " ", io.count_option(fs.seek(file, 0))!);
let input = fs.reader(file);
print(io.bytes_option(io.read_exact(input, 3))!, " ", io.bytes_option(io.read_all(input))!, " ", io.bytes_option(io.read_all(input))!);
print(io.count_option(fs.seek(file, -2, fs.END))!, " ", io.count_option(fs.seek(file, -100)));
print(fs.close(file) == none, " ", fs.close(file) == none, " ", out.write(payload, 0, 1) == io.CLOSED);
print(io.count_option(fs.size(path))!);

// Read-only: no writing. Invalid ranges do not consume any bytes.
let ro = fs.file_option(fs.open(path))!;
print(io.succeeded(fs.write_all(ro, bytes("x"))), " ", fs.read_into(ro, payload, 0, 0), " ", fs.read_into(ro, payload, 0, -5) == io.INVALID);
print(len(io.bytes_option(fs.read_all(ro))!), " ", fs.close(ro) == none);

// Append: write-only, and every write lands at the end.
let ap = fs.file_option(fs.open_append(path))!;
print(fs.read_into(ap, payload, 0, 1) < 0, " ", io.succeeded(fs.write_all(ap, bytes("!"))));
print(io.count_option(fs.seek(ap, 0))!, " ", io.succeeded(fs.write_all(ap, bytes("?"))), " ", fs.close(ap) == none);
print(io.bytes_option(fs.read(path))!);

// r+: both ways, from the start, no truncation.
let rw = fs.file_option(fs.open_update(path))!;
print(io.succeeded(fs.write_all(rw, bytes("IO"))), " ", io.bytes_option(io.read_exact(fs.reader(rw), 1))!, " ", fs.close(rw) == none);
print(io.bytes_option(fs.read(path))![0:4], " ", io.count_option(fs.size(path))!);

// x: the file must not exist; a+ reads and appends; w truncates.
print(fs.file_option(fs.create_new(path)) == none);
let nx = path + ".new";
let x = fs.file_option(fs.open(nx, "x+"))!;
print(x.fd > 2, " ", io.succeeded(fs.write_all(x, bytes("new"))), " ", io.count_option(fs.seek(x, 0))!, " ", from_bytes(io.bytes_option(fs.read_all(x))!), " ", fs.close(x) == none);
let ar = fs.file_option(fs.open(nx, "a+"))!;
print(io.succeeded(fs.write_all(ar, bytes("er"))), " ", io.count_option(fs.seek(ar, 0))!, " ", from_bytes(io.bytes_option(fs.read_all(ar))!), " ", fs.close(ar) == none);
let wt = fs.file_option(fs.create(nx))!;
print(fs.close(wt) == none, " ", io.count_option(fs.size(nx))!);
print(fs.remove_file(path) == none, " ", fs.remove_file(nx) == none);
