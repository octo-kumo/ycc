// flags: --ob=full --ob-seed=3
def ops(a: long, b: long) -> long {
    let r = 0;
    if (a == b) { r += 1 };
    if (a != b) { r += 2 };
    if (a < b) { r += 4 };
    if (a <= b) { r += 8 };
    if (a > b) { r += 16 };
    if (a >= b) { r += 32 };
    r
};
def bits(n: long) -> long { (~n) + (0 - n) + (n & 15) + (n | 3) + (n ^ 5) };
def loop(n: long) -> long {
    let i = 0;
    let s = 0;
    while (i < n) { s += i; i += 1 };
    s
};
def main() -> long {
    println(ops(3, 3) as str + " " + ops(2, 5) as str + " " + ops(7, 1) as str + " " + bits(6) as str + " " + loop(5) as str);
    0
};
let r = main();
