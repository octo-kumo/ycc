// signed division and modulo, including the idiv overflow pair
println(7 / -2);
println(-7 / 2);
println(-7 / -2);
println(7 / 2);
println(7 % -2);
println(-7 % 2);
println(-7 % -2);
println(7 % 2);

// LONG_MIN: idiv raises #DE on LONG_MIN / -1, and LONG_MIN % -1 with it
let mn = -9223372036854775807 - 1;
println(mn);
println(mn / -1);
println(mn % -1);
println(mn / 2);
println(mn % 3);
println(mn / -2);

// through variables, so nothing is constant-folded away
let a = -100;
let b = 7;
println(a / b);
println(a % b);
println(b / a);
println(b % a);
