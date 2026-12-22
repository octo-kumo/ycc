// A negative shift count stops the program: x86 would quietly shift by
// the count's low 6 bits.
let n = 3 - 4;
println(1 << 2);
println(1 << n);
println("unreachable");
