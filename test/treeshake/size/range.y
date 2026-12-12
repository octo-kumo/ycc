let a: [byte; 3] = [0; 3];
for i in 0..3 {
    a[i] = i + 40;
    let p = &a[i];
    *p = a[i];
};
syscall(60, a[2] + 0);
