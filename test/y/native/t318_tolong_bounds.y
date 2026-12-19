// Checked conversion includes LONG_MIN and rejects overflow, NaN and infinity.
print((-9223372036854775808.0 to long)!);
print(9.3e18 to long == none);
print((0.0 / 0.0) to long == none, " ", (1.0 / 0.0) to long == none);