import fs;

def main(args: [str]) -> long {
    if (len(args) != 2) {
        eputs("usage: count_bytes FILE\n");
        return 2;
    };
    let fd = fs.open_file(args[1], "r");
    if (fd < 0) {
        eputs("cannot open " + args[1] + "\n");
        return 1;
    };
    let buffer: [byte] = [0; 8192];
    let total = 0;
    let count = fs.read_into(fd, buffer, 0, len(buffer));
    while (count > 0) {
        total += count;
        count = fs.read_into(fd, buffer, 0, len(buffer));
    };
    let closed = fs.close_file(fd);
    if (count < 0 || !closed) {
        eputs("cannot read or close " + args[1] + "\n");
        return 1;
    };
    print(total);
    0
};

exit(main(argv()));
