// W5 /app: files.bin is the read-only bundle, /proc and /dev stay synthetic.
import fs;
import env;
import io;
region {
    let t = io.text_option(fs.read_text("/app/hello.txt"));
    if (t == none) { puts("missing app file\n"); } else { puts(unwrap(t)); };
    let st = io.text_option(fs.read_text("/proc/self/status"));
    if (st != none) {
        if (index_of(unwrap(st), "Name:\t") >= 0) { puts("proc ok\n"); } else { puts("proc bad\n"); };
    };
    puts("devnull " + tostring(fs.exists("/dev/null")) + "\n");
    puts("cwd " + io.text_option(env.cwd())! + "\n");
};
