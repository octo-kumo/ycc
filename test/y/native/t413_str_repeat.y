// `s.repeat(n)` is one zeroed buffer (prelude.s y_bytes_zero), one copy of s,
// and one forward copy that repeats it (y_copy_fwd): byte by byte for a short
// s, a word at a time for one of eight bytes or more.
println("ab".repeat(5));
println("x".repeat(0).length);
println("abcdefghij".repeat(3));
println("-".repeat(20));
println("7".pad_left(5, "0"));
println("q".repeat(-3).length);
let big = "xyz".repeat(100000);
println(big.length);
println(big[299997:]);
println("".repeat(4).length);
