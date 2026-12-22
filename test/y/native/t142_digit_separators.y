// Decimal literals may separate digits with `_` after the first digit of
// each part (whole, fraction, exponent). The lexer drops the separators,
// so whatever reads the literal (array lengths, shift counts, defaults,
// f-string fields) sees plain digits.
println(1_000_000);
println(1__0);
println(7_);
println(0_17);
println(9_223_372_036_854_775_807);
println(1_000 == 1000);
println(-2_5);
println(1_000.25);
println(0.000_5 * 1_000);
println(1_.5);
println(2.5_e1);
println(1e1_0);
println(1_e3);
let a = [0; 1_0];
println(len(a));
let b: [long; 1_2] = [7; 12];
println(len(b));
println(1 << 1_0);
println(1_024 >> 1_0);
let s = 0;
for i in 1_0..1_3 { s += i; };
println(s);
def f(x: long, d = 1_000) -> long { x + d };
println(f(1));
println(f(1, 2));
println(f"{1_000}|{2_0 * 2}");
