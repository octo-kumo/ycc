// W5 browser console: stdout, stdin from ?stdin=, and a stderr line.
import fs;
puts("out before\n");
region {
    let b: [byte] = [0; 256];
    let n = fs.read_into(fs.from_fd(0), b, 0, len(b));
    if (n > 0) { puts(from_bytes(b[:n])); };
};
eputs("stderr line\n");
