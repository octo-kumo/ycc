def walk(p: *long) -> long {
    for i in 0..8 { p = p + 1; };
    *(p - 8)
};
let x = 42;
syscall(60, walk(&x));
