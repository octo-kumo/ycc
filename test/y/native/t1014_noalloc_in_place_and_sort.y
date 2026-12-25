// Regression: BUG-054 (noalloc sort), BUG-106 (in-place array methods), BUG-177 (noalloc func values)
def add_na(a: long, b: long) noalloc -> long { a + b }
def work(xs: [long], cb: (long, long) noalloc -> long) noalloc -> long {
    xs.sort((a, b) => a - b);
    let r = xs.remove(0);
    let f = cb;
    f(r, xs[0])
}
let xs = [3, 1, 2];
println(work(xs, add_na));
println(xs);
