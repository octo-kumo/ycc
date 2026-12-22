// A userland program: the ordinary Linux target, unchanged.
print("hello from userland\n");
let xs: [long] = [];
let i = 0;
while (i < 5) { xs += i * i; i = i + 1; };
println("sum: " + (xs[0] + xs[1] + xs[2] + xs[3] + xs[4]) as str);
