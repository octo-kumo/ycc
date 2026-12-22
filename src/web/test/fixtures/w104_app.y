// W5 /app: files.bin is the read-only bundle, /proc and /dev stay synthetic.
import fs;
import env;
import io;
region {
    let t = io.text_option(fs.read_text("/app/hello.txt"));
    if (t == none) { print("missing app file\n"); } else { print(unwrap(t)); };
    let st = io.text_option(fs.read_text("/proc/self/status"));
    if (st != none) {
        if (index_of(unwrap(st), "Name:\t") >= 0) { print("proc ok\n"); } else { print("proc bad\n"); };
    };
    print("devnull " + fs.exists("/dev/null") as str + "\n");
    print("cwd " + io.text_option(env.cwd())! + "\n");
};
