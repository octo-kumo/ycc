import fs;
import io;

def make_chunk() -> str {
    let bytes: [byte] = [];
    let i = 0;
    while (i < 4096) {
        bytes += 65;
        i = i + 1;
    };
    let part = from_bytes(bytes);
    let out = "";
    i = 0;
    while (i < 16) {
        out = out + part;
        i = i + 1;
    };
    out
};

def run() -> Result<long, io.Error> {
    let path = "std_io_bench_" + syscall(39) as str + ".dat";
    let chunk = bytes(make_chunk());
    let size = len(chunk);
    let chunks = 32;
    let file = try fs.create(path);
    let i = 0;
    let written = 0;
    while (i < chunks) {
        written += try file.write_all(chunk);
        i = i + 1;
    };
    if (!(file.close() is Ok<void>)) { exit(1); };

    let input = try fs.open(path);
    let buffer: [long; 8192] = [0; 8192];
    let total = 0;
    let checksum = 0;
    while (true) {
        let n = syscall(0, input.fd, &buffer[0], size);
        if (n <= 0) { break; };
        total += n;
        for word in 0..n / 8 {
            if (buffer[word] != 0x4141414141414141) { exit(1); };
            checksum += 520;
        };
    };
    input.close();
    fs.remove_file(path);
    if (written != chunks * size || total != written) { exit(1); };
    { value: checksum }
}

match run() {
    { value: checksum } => println(checksum),
    { error: _ } => exit(1)
}
