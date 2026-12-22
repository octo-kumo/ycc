let x = 1;
println(x);
let x = 2; // expect-warning: 'x' is declared more than once; the last declaration counts (the earlier one at line 1)
println(x);
let y = x + 10;
println(y);
def f(a: long) -> long {
    let a = a + 100;
    println(a);
    let b = 5;
    println(b);
    let b = 6;
    println(b);
    a + b
};
println(f(1));
println(x);
