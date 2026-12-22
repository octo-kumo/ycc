// ttyt MODE -- exercises the console from the session driver's side.  Each mode
// prints "$ " when it wants the next line the driver types (the driver sends a
// line whenever the output ends in "$ ").
import ulib;

let tm: [byte; 40] = [0; 40];
let buf: [byte; 256] = [0; 256];
let orig: [byte; 40] = [0; 40];

def get() -> void { syscall(16, 0, 21505, ptr_addr(&tm[0])); };
def set() -> void { syscall(16, 0, 21506, ptr_addr(&tm[0])); };

def dump(n: long) -> void {
    let s = "[" + n as str + "]";
    let i = 0;
    while (i < n) {
        s += " " + buf[i] as str;
        i = i + 1;
    };
    print(s + "\n");
};

let a = argv();
let mode = a[1];
get();
let oi = 0;
while (oi < 40) { orig[oi] = tm[oi]; oi = oi + 1; };
if (mode == "canon") {
    tm[12] = 59;
    tm[13] = 138;
    tm[1] = (tm[1] | 1) as byte;
    tm[17 + 6] = 1;
    set();
    // two canonical lines, then ^D at the start of a line
    print("$ ");
    let n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
    print("$ ");
    n = syscall(0, 0, ptr_addr(&buf[0]), 3);
    dump(n);
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
    print("$ ");
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
    print("$ ");
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
} else if (mode == "raw") {
    // raw, VMIN=1: bytes as typed
    tm[12] = (tm[12] & 244) as byte;
    tm[1] = (tm[1] & 254) as byte;
    tm[17 + 6] = 4;
    tm[17 + 5] = 0;
    set();
    print("$ ");
    let n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
} else if (mode == "poll0") {
    // VMIN=0: returns at once, nothing there
    tm[12] = (tm[12] & 244) as byte;
    tm[17 + 6] = 0;
    tm[17 + 5] = 0;
    set();
    let n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
    tm[17 + 6] = 0;
    tm[17 + 5] = 5;
    set();
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
} else if (mode == "fionread") {
    tm[12] = (tm[12] & 244) as byte;
    tm[17 + 6] = 1;
    set();
    print("$ ");
    let n = syscall(0, 0, ptr_addr(&buf[0]), 1);
    let k: [long; 1] = [0 - 1; 1];
    syscall(16, 0, 21531, ptr_addr(&k[0]));
    print("nread " + (k[0] & 4294967295) as str + "\n");
    n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
} else if (mode == "isig") {
    // ^C is a byte with ISIG off
    tm[12] = (tm[12] & 244) as byte;
    tm[17 + 6] = 2;
    set();
    print("$ ");
    let n = syscall(0, 0, ptr_addr(&buf[0]), 100);
    dump(n);
} else if (mode == "pgrp") {
    let g: [long; 1] = [0; 1];
    let r = syscall(16, 0, 21519, ptr_addr(&g[0]));
    print("tiocgpgrp " + r as str + " " + (g[0] & 4294967295 > 0) as str + "\n");
    g[0] = 77;
    r = syscall(16, 0, 21520, ptr_addr(&g[0]));
    g[0] = 0;
    syscall(16, 0, 21519, ptr_addr(&g[0]));
    print("tiocspgrp " + r as str + " " + (g[0] & 4294967295) as str + "\n");
};
syscall(16, 0, 21506, ptr_addr(&orig[0]));
