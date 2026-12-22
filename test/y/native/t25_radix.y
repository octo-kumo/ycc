// Radix integer literals in the native backend: 0x/0X hex, 0b/0B binary,
// with `_` separators. The emitter normalizes them to decimal immediates
// (the assembler only understands plain decimal).
println(0xff);
println(0xFFAB);
println(0XFF);
println(0b101);
println(0B1111);
println(0x10 + 0b10);
println(0xdead_beef);
let mask = 0xF0;
let bits = 0b1010;
println(mask + bits);
println(42);
