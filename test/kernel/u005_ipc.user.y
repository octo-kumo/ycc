let a = argv();
if (a[1] == "srv") {
    let buf: [long; 5] = [0, 0, 0, 0, 0];
    print("S1\n");
    let p: long = ptr_addr(&buf[0]);
    let tag = syscall(1025, p);
    print("S2\n");
    syscall(1026, buf[0] * 2);
    print("S2b\n");
    print("S3\n");
    let tag2 = syscall(1025, p);
    print("S4\n");
    syscall(1026, tag2 * 2);
    print("server done\n");
} else {
    print("C1\n");
    let port: long = (a[2] to long)!;
    let r1 = syscall(1024, port, 21, 0, 0, 0);
    print("C2\n");
    println("client got " + r1 as str);
    let r2 = syscall(1024, port, 5, 0, 0, 0);
    println("client got " + r2 as str);
};
