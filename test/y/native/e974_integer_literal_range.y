// expect-error: 13:9: error: integer literal '18446744073709551616' does not fit in 64 bits; add 'n' for a bigint
// expect-error: 14:9: error: integer literal '0x1_0000_0000_0000_0000' does not fit in 64 bits; add 'n' for a bigint
// expect-error: 15:9: error: integer literal '-9223372036854775809' does not fit in a long; add 'n' for a bigint
// expect-error: 17:12: error: integer literal '18446744073709551617' does not fit in 64 bits; add 'n' for a bigint
// expect-error: 18:11: error: integer literal '18446744073709551617' does not fit in 64 bits; add 'n' for a bigint
// expect-error: 19:15: error: let 'l': expected long, got u64; use 'as long' or 'to long'
// expect-error: 20:15: error: let 'b': expected byte, got u64; use 'as byte' or 'to byte'
// expect-error: 21:16: error: let 'f': expected float, got u64; use 'as float' or 'to float'
//
// Each of these once kept its low 64 bits without a word.
//

println(18446744073709551616);
println(0x1_0000_0000_0000_0000);
println(-9223372036854775809);
let xs = [1, 2, 3];
println(xs[18446744073709551617]);
match 1 { 18446744073709551617 => println("hit"), _ => println("no") };
let l: long = 9223372036854775808;
let b: byte = 18446744073709551615;
let f: float = 9223372036854775809;
