// W5 persistence: write or read /home/web/persist.txt across page runs.
import fs;
import io;
let p = "/home/web/persist.txt";
let mode = "write";
if (argv().length > 1) { mode = argv()[1]; };
if (mode == "write") {
    let ok = (if let { value: _ } = fs.write_text(p, "persisted\n") { true } else { false });
    print("write " + ok as str + "\n");
} else {
    region {
        let t = (if let { value: _v } = fs.read_text(p) { some(_v) } else { none });
        if (t == none) { print("missing\n"); } else { print(unwrap(t)); };
    };
};
