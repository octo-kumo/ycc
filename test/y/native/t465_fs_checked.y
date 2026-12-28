// scratch
import fs;
import io;
let path = "bytes.txt";
fs.write_text(path, "abc");
fs.write_text("empty.txt", "");
def read_text_case(path: str, limit: long) -> void {
    match fs.read_text(path, limit) {
        { value: text } => println("text ", len(text), ":", text),
        { error: err } => {
            if (err.code == io.LIMIT) { println("limit ", limit); }
            else { println(err.operation, " ", err.code < 0); };
        }
    };
};
read_text_case(path, 3);
read_text_case(path, 2);
read_text_case("empty.txt", 0);
read_text_case("missing.txt", 3);
read_text_case(".", 3);
read_text_case(path, -1);
let file = (if let { value: _v } = (fs.open(path)) { some(_v) } else { none })!;
let reader = fs.reader(file);
let buf = io.buffer(4);
println(reader.read(buf, 1, 3), " ", buf[0] == 0, " ", from_bytes(buf[1:]));
println(reader.read(buf, 0, 4));
let closed = fs.close(file);
println(closed is Ok<void>, " ", reader.read(buf, 0, 1) == io.CLOSED, " ", reader.read(buf, 1, 4) == io.INVALID);

// Stress the generic pump independently of OS short-transfer timing.
let parts: [byte] = [];
let interrupted = false;
def short_write(data: [byte], start: long, n: long) -> long {
    if (!interrupted) { interrupted = true; return -4; };
    parts += data[start];
    1
};
let sink: io.Writer = { write: short_write };
let input = (if let { value: _v } = (fs.open(path)) { some(_v) } else { none })!;
println((if let { value: _v } = (io.copy(sink, fs.reader(input))) { some(_v) } else { none })!, " ", from_bytes(parts));
match io.read_exact(fs.reader(input), 1) {
    { error: err } => println(err.code == io.TRUNCATED),
    { value: _ } => println("missing EOF error")
};
fs.seek(input, 0);
match io.read_all(fs.reader(input), 1) {
    { error: err } => println(err.code == io.LIMIT, " ", from_bytes((if let { value: _v } = (fs.read_all(input)) { some(_v) } else { none })!)),
    { value: _ } => println("unexpected oversized success")
};
fs.close(input);
def stalled(buf: [byte], start: long, n: long) -> long { 0 };
let blocked: io.Writer = { write: stalled };
match io.write_all(blocked, bytes("x")) {
    { error: err } => println(err.code == io.NO_PROGRESS),
    { value: _ } => println("missing write error")
};
let calls = 0;
def failing(buf: [byte], start: long, n: long) -> long {
    if (calls > 0) { return -123; };
    calls += 1;
    buf[start] = 65;
    1
};
let broken: io.Reader = { read: failing };
match io.read_all(broken, 2) {
    { error: err } => println(err.operation, " ", err.code),
    { value: _ } => println("unexpected partial success")
};
