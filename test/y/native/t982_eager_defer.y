def next(n: long) -> long { println("arg ", n); n }
def demo() {
    let n = 1;
    let xs = [1];
    defer println(n);
    defer { println(n); };
    defer println(next(n), " ", xs);
    n = 2;
    xs += n;
    println("body");
}
demo();
