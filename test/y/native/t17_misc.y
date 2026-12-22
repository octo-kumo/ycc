def max3(a: long, b: long, c: long) -> long {
    if (a > b) { if (a > c) { a } else { c } } else if (b > c) { b } else { c }
};
println(max3(1, 2, 3));
println(max3(3, 2, 1));
def add(a: long, b: long) -> long { a + b };
def double(x: long) -> long { x * 2 };
println(double(add(3, 4)));
let n = 0;
while (n > 0) { n = n + 1; };
println(n);
if (false) { println(1); };
println(0 - 7);
println(-(3 + 4));
println(!false);
println(17 % 5);
let z = 0;
if (true) { let z = 5; println(z); };
println(z);
