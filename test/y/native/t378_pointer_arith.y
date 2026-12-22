// Pointer arithmetic: p +/- n moves by whole elements (the pointee's
// width), n + p is the mirror, p - q counts elements, and +=/-=/++/-- work
// through the same scaling. Comparison stays the raw address order.
let a = [10, 20, 30, 40];
let p = a.ptr;
println(*(p + 1));
println(*(1 + p));
println(*(p + 3));
println(p - a.ptr);
let q = p + 2;
println(q - p);
println(q > p, q == p + 2);
q -= 1;
println(*q);
q++;
println(*q);
q = q - 2;
println(*q);

let bytes: [byte; 4] = [65, 66, 67, 68];
let b: *byte = &bytes[0];
println(*(b + 1));
println(*(3 + b));
println(b + 3 - b);
b += 2;
println(*b);
b--;
println(*b);

let fixed: [long; 3] = [7, 8, 9];
let f = fixed.ptr;
println(*(f + 2));
println((f + 2) - f);
println(*(f + 2));
