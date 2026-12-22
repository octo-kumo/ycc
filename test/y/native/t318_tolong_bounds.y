// Checked conversion includes LONG_MIN and rejects overflow, NaN and infinity.
println((-9223372036854775808.0 to long)!);
println(9.3e18 to long == none);
println((0.0 / 0.0) to long == none, " ", (1.0 / 0.0) to long == none);