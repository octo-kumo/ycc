import fs;

def main(args: [str]) -> long {
    if (len(args) != 2) {
        eprint("usage: count_bytes FILE\n");
        return 2;
    };
    let opened: fs.File? = match fs.open(args[1]) { { value: v } => some(v), { error: _ } => none };
    if (opened == none) {
        eprint("cannot open " + args[1] + "\n");
        return 1;
    };
    let file = opened!;
    let buffer: [byte] = [0; 8192];
    let total = 0;
    let count = fs.read_into(file, buffer, 0, len(buffer));
    while (count > 0) {
        total += count;
        count = fs.read_into(file, buffer, 0, len(buffer));
    };
    if (!(fs.close(file) is Ok<void>) || count < 0) {
        eprint("cannot read or close " + args[1] + "\n");
        return 1;
    };
    println(total);
    0
};

exit(main(argv()));
