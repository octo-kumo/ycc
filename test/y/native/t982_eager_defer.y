def next(n: long) -> long { print("arg ", n); n }
def demo() {
    let n = 1;
    let xs = [1];
    defer print(n);
    defer { print(n); };
    defer print(next(n), " ", xs);
    n = 2;
    xs += n;
    print("body");
}
demo();
