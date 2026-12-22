// floats: literals, arithmetic, comparison, stringification, negation
let a = 1.5;
let b = 0.25;
println(a + b);
println(a - b);
println(a * b);
println(a / b);
println(-a);
println(a > b);
println(a < b);
println(a == 1.5);
println(a != b);
println(a >= 1.5);
println(b <= 0.25);

// long widens to float
let c: float = 2.0;
println(c * 3.0);

// stringification
println("a = " + a);
println("pi = " + 3.14159265);
println(0.5 as str);

// float-returning function
def half(x: float) -> float {
    x / 2.0
};
println(half(9.0));

// accumulation in a loop
let sum = 0.0;
let i = 0;
while (i < 4) {
    sum = sum + 0.5;
    i = i + 1;
};
println(sum);
