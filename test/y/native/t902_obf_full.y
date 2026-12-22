// flags: --ob=full --ob-seed=1
def fib(n: long) -> long {
    if (n < 2) { n } else { self(n - 1) + self(n - 2) }
};

def main() -> long {
    let xs = [1, 2, 3];
    xs += 4;
    let s = "ok";
    println(fib(10) as str + " " + (xs[0] + xs[3]) as str);
    println(s + " " + len(s) as str);
    0
};

let r = main();
