// A decimal literal from 2^63 to 2^64 - 1 is a u64; a radix literal spells its
// 64 bits. e974 has the ones that do not fit.
println(9223372036854775807, " ", -9223372036854775808, " ", 9223372036854775808);
let a: u64 = 18446744073709551615;
let b: u64 = 0xFFFF_FFFF_FFFF_FFFF;
let c: u64 = 0x8000000000000000;
println(a, " ", b, " ", c, " ", a == b, " ", a > c);
println(0xFFFFFFFFFFFFFFFF, " ", 0b1111, " ", 0o1777777777777777777777);
const MAX = 18446744073709551615;
println(MAX, " ", MAX / 10, " ", [c, 18446744073709551615]);
let f: float = 9223372036854775808;
println(f);
def g(x = 9223372036854775808) -> str { x as str };
println(g());
let small: i8 = -128;
println(small, " ", 0xFFb, " ", 255b, " ", 000000000000000000000000000001);
