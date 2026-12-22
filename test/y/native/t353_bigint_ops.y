import math;

def add(a: bigint, b: bigint) -> bigint { a + b };

def main() -> long {
    println(1000n);
    println(2n + 3n * 4n);
    println(1000n / 7n);
    println(1000n % 7n);
    println(0 - 5n);
    println(0b1010n + 0o17n + 0xFFn);
    println(5n == 5);
    println(5n < 6);
    println(5n > 4.5 as bigint);
    println(123456789n to long);
    println(123n to float);
    println(add(20n, 22));
    let xs: [bigint] = [1n, 2n];
    let ys: [bigint] = [1n, 2n];
    println(xs == ys);
    let o: bigint? = some(9n);
    println(o);
    println("big=" + 1000n);
    println(f"{1000n}");
    println(math.isnan(0.0 / 0.0));
    println(math.isnan(1.0));
    0
};
exit(main());
