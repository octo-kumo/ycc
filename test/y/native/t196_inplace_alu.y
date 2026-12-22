// Every `x op= v` and `x++` a plain long local takes in place, with the value
// printed at each step (B2, and the `*` that has no immediate form).
def f(n: long) -> long {
  let x: long = 3;
  x += 4;
  println(x);
  x -= 2;
  println(x);
  x *= 5;          // no `imul $imm, mem`: the register form, not a broken one
  println(x);
  x *= n;          // and a non-literal right-hand side
  println(x);
  x |= 8;
  println(x);
  x &= 12;
  println(x);
  x ^= 1;
  println(x);
  x++;
  println(x);
  x--;
  x--;
  println(x);
  // the same operators as an expression keep the desugar (the value is read)
  let y: long = 2;
  let z: long = { y *= 3; y };
  println(z);
  println(y);
  println(y++);
  println(y);
  return x
};
println(f(2));
// a byte target is not a plain long: the desugar stays
def g(b: byte) -> byte {
  b += 1;
  println(b);
  b++;
  b
};
println(g(3));
// a global is a .bss cell, not a frame slot: the desugar stays
let g1: long = 6;
g1 += 1;
g1 *= 3;
println(g1);