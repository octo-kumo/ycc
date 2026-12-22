// flags: --ob=full --ob-seed=1
def add(a: long, b: long) -> long { a + b }
def sq(n: long) -> long { n * n }
def choose(n: long) -> long { if (n > 3) { n - 1 } else { n + 1 } }
def main() -> long {
    println(add(2, 3) as str + " " + sq(4) as str + " " + choose(9) as str + " " + choose(1) as str);
    0
};
let r = main();
