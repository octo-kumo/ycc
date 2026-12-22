let x: long = 41;
let p: *long = &x;
println(*p);
*p = *p + 1;
println(x);
let q = &x;
println(*q);
println(p == q);
