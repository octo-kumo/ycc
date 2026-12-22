// *p through a *byte loads and stores one byte (it used to move 8, so the
// load read the neighbours too and the store clobbered them).
let b: [byte] = ['a', 'b', 'c', 'd'];
let p = &b[0];
println(*p);
*p = 'z';
println(b[0]);
println(b[1]);