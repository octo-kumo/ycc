// An assignment ending a block gives the block its value: the value
// stored (Section "Assignment").
let x = 0;
let y = { x = 5 };
println(x);
println(y);
let s = "a";
let t = { s = s + "b" };
println(t);
def f(n: long) -> long { x = n * 2 };
println(f(4));
println(x);
let q = { x += 2 };
println(q);
println(x++ + 10);
println(x);
