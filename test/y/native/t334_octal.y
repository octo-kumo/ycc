// Octal literals: `0o` / `0O`, with `_` grouping, and the radix literals it
// now shares one prefix test with (`radix_of` in lexer.y, which retired the
// copies in parser, types, native and lint).
//
// The value is the octal reading, not a decimal one: 0o644 is 420 and 0o755 is
// 493, which is what std/fs.y's mode arguments have been spelling the long way
// round. A leading zero with no `o` stays decimal -- `017` is 17 -- so no
// existing program changes meaning.
println(0o644);
println(0o755);
println(0o7_5_5);
println(0O17);
println(0o0);
println(0o777);
// the radix literals it shares the prefix test with
println(0x1f);
println(0b101);
// and a leading-zero decimal, unchanged
println(017);
// in arithmetic and as a fixed-array size, the two other readers of a literal
println(0o10 + 0o10);
let a: [long; 0o4] = [1, 2, 3, 4];
println(len(a));
// the formatter's own output reads back: {420:o} is 644
println(f"{0o644:o}");
println(f"{0o755:#o}");
