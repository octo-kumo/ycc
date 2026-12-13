// W5 persistence: write or read /home/web/persist.txt across page runs.
import fs;
import io;
let p = "/home/web/persist.txt";
let mode = "write";
if (argv().length > 1) { mode = argv()[1]; };
if (mode == "write") {
    let ok = io.succeeded(fs.write_text(p, "persisted\n"));
    puts("write " + tostring(ok) + "\n");
} else {
    region {
        let t = io.text_option(fs.read_text(p));
        if (t == none) { puts("missing\n"); } else { puts(unwrap(t)); };
    };
};
