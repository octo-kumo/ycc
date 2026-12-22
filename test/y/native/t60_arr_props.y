// .length on arrays and strings; .ptr on arrays: a *T to the first element
// (a *byte reads and writes exactly one byte).
let a = [1, 2, 3];
println(a.length);
let s = "hello";
println(s.length);
println("".length);
let b: [byte] = ['a', 'b', 'c', 'd'];
let p = b.ptr;
println(*p);
*p = 'z';
println(b[0]);
println(b[1]);
println(b[2]);
let q = a.ptr;
println(*q);
*q = 9;
println(a);
let e: [long] = [];
println(e.length);
let rs = [{x: 1}, {x: 2}];
println(rs.length);
println(a.length + s.length);