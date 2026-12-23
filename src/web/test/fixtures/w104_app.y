// W5 /app: files.bin is the read-only bundle, /proc and /dev stay synthetic.
import fs;
import env;
import io;
region {
    let t = (if let { value: _v } = fs.read_text("/app/hello.txt") { some(_v) } else { none });
    if (t == none) { print("missing app file\n"); } else { print(unwrap(t)); };
    let st = (if let { value: _v } = fs.read_text("/proc/self/status") { some(_v) } else { none });
    if (st != none) {
        if (index_of(unwrap(st), "Name:\t") >= 0) { print("proc ok\n"); } else { print("proc bad\n"); };
    };
    print("devnull " + fs.exists("/dev/null") as str + "\n");
    print("cwd " + (if let { value: _v } = env.cwd() { some(_v) } else { none })! + "\n");
};
