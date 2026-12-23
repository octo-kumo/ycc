// The array-method closures come in shapes: the element alone, element and
// index, or no parameter at all, and `v => v`, `(e, i) => ...` and
// `def(e, i) { ... }` are the same closure literal. An empty array answers
// the identity of each method; a [byte] and a fixed [T; N] receiver work
// with the methods that do not change its length.
def main() -> long {
    let a = [10, 20, 30];
    println(a.map((e, i) => e + i));
    println(a.filter((e, i) => i > 0));
    println(a.map(v => v * 2));
    let c = 0;
    a.foreach((e, i) => { c = c + e + i; });
    println(c);
    let seen: [long] = [];
    a.foreach((e) => { seen += e; });
    println(seen);
    let n = 0;
    a.foreach(() => { n = n + 1; });
    println(n);
    println(a.all((e, i) => e >= i * 10));
    println(a.some((e, i) => e == i * 10 + 30));
    if let some(f) = a.find((e, i) => i == 2) { println(f); } else { println(-1); };
    println(a.map(def(e, i) { e + i }));
    println(a.reduce(def(acc, v) { acc + v }, 100));
    let z: [long] = [];
    println(z.all((e) => false));
    println(z.some((e) => true));
    println(z.map((e) => e));
    println(z.index(1));
    let zz: [[long]] = [];
    println(zz.flat());
    let b: [byte] = [1, 2, 3];
    println(b.pop()!);
    b.push(4);
    println(b);
    println(b.map((x) => x + 1));
    let f: [long; 3] = [3, 1, 2];
    println(f.map((e) => e * 10));
    println(f.index(1));
    f.sort((x, y) => x - y);
    println(f);
    0
};
exit(main());
