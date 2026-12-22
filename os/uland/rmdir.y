// rmdir dir... -- remove empty directories.
import ulib;
let a = argv();
if (len(a) < 2) { print("usage: rmdir <dir>...\n"); exit(1); };
let bad = 0;
let i = 1;
while (i < len(a)) {
    if (ulib.rmdir(a[i]) < 0) {
        print("rmdir: " + a[i] + ": cannot remove (missing, not a directory or not empty)\n");
        bad = 1;
    };
    i = i + 1;
};
exit(bad);
