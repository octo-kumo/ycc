// Regression: BUG-144 (rebinding capture-free function literal corrupts frame)
def run() -> long {
    let f: (long) -> long = (x: long) => x + 10;
    let a = f(10);
    f = (x: long) => x + 20;
    let b = f(10);
    a + b
}
println(run());
