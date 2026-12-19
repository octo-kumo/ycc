def visit(n: long) -> long {
    let a: [byte; 300] = [0; 300];
    let old = a[0];
    a[0] = n as byte;
    if (n > 0) { return old + self(n - 1) + a[0]; };
    old
};
syscall(60, visit(6) + visit(6));
