// The global binding, its aliases and independent calls all keep their identity.
let a: [byte; 3] = [0; 3];
let b: [byte; 3] = [0; 3];
let alias = a;
for i in 0..3 { alias[i] = (i + 1) as byte; };
let p = &a[1];
*p = 42;
println(a[0], " ", alias[1], " ", a[2], " ", b[1]);
a = b;
a[1] = 7;
println(*p, " ", b[1]);

def work(n: long) -> long {
    let local: [byte; 3] = [0; 3];
    let old = local[0];
    local[0] = n as byte;
    if (n == 0) { return old; };
    self(n - 1) + local[0] + old
};
let left = spawn { work(10) };
let right = spawn { work(20) };
println(join left);
println(join right);
