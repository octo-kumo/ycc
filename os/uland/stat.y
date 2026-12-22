// stat path... -- type, size, inode, links and mode of each path.
import ulib;
let a = argv();
if (len(a) < 2) { print("usage: stat <path>...\n"); exit(1); };
let bad = 0;
let i = 1;
while (i < len(a)) {
    let s = ulib.stat(a[i]);
    if (s == none) {
        print("stat: " + a[i] + ": no such file or directory\n");
        bad = 1;
    } else {
        let k = s!.mode & ulib.S_IFMT;
        let t = if (k == ulib.S_IFDIR) { "directory" } else if (k == ulib.S_IFREG) { "regular file" } else if (k == 8192) { "character device" } else if (k == 49152) { "socket" } else { "other" };
        print("  File: " + a[i] + "\n");
        print("  Type: " + t + "\n");
        print("  Size: " + s!.size as str + "\n");
        print(" Inode: " + s!.ino as str + "  Links: " + s!.nlink as str + "\n");
        print("  Mode: " + ((s!.mode & 4095) / 512 % 8) as str + ((s!.mode & 511) / 64) as str + ((s!.mode & 63) / 8) as str + (s!.mode & 7) as str + "\n");
    };
    i = i + 1;
};
exit(bad);
