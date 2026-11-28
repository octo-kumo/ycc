// scratch
import fs;
let path = "bytes.txt";
fs.write_file(path, "abc");
fs.write_file("empty.txt", "");
def read_text_case(path: str, limit: long) -> void {
    match fs.read_text(path, limit) {
        fs.FileText value => print("text ", len(value.text), ":", value.text),
        fs.IoError err => print(err.operation, " ", err.code < 0),
        fs.FileLimit err => print("limit ", err.max_bytes)
    };
};
read_text_case(path, 3);
read_text_case(path, 2);
read_text_case("empty.txt", 0);
read_text_case("missing.txt", 3);
read_text_case(".", 3);
read_text_case(path, -1);
let saved = -1;
let buf: [byte] = [0; 4];
let ok = fs.with_file(path, "r", (fd: long) => {
    saved = fd;
    print(fs.read_into(fd, buf, 1, 3), " ", from_bytes(buf[1:]));
    print(fs.read_into(fd, buf, 0, 4));
});
print(ok, " ", fs.read_into(saved, buf, 0, 1) < 0, " ", fs.read_into(saved, buf, 1, 4) < 0);
