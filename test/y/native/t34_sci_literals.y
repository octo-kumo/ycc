// scientific-notation literals (the exponent folds into the scale factor)
println(1e3);
println(1E3);
println(1e+3);
println(1.5e-2);
println(2.5e2);
println(1e0);
println(1.6e-19);
println(7.5e-1);
println(1e9);
println(1.23456e4);

// radix literals keep their meaning: 0xE1 / 0b101 are not exponents
println(0xff);
println(0b101);
println(0xE1);
println(0XAB);

// exponents mix with arithmetic like any other float
println(1e3 + 1.5);
println(2e2 * 3.0);
println(1e3 / 4.0);
let c = 3e2;
println(c - 1.0);
println(c > 299.0);
