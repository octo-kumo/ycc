// flags: --ob=full --ob-seed=5
// The bytecode VM's call bridge: recursion and four stack arguments.
def fact(n: long) -> long { if (n <= 1) { 1 } else { n * fact(n - 1) } };
def sum4(a: long, b: long, c: long, d: long) -> long { a + b + c + d };
def main() -> long {
    println(fact(6) as str + " " + sum4(1, 2, 3, 4) as str);
    let xs = [1, 2, 3];
    let s = 0;
    for i in 0..3 { s += xs[i]; };
    println(s as str);
    0
};
let r = main();
