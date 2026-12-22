def local(n: long) {
    let r = { a: n, b: n + 1 };
    let xs = [r.a, r.b];
    let bytes: [byte; 2] = [5; 2];
    r.a++;
    for i in 0..len(xs) { xs[i] = xs[i] + 1 }
    r.a + xs[0] + xs[1] + bytes[0]
}
def calls(n: long) {
    let next = () => ++n;
    next() + next()
}
def saved(n: long) {
    let r = { value: n };
    let xs = [n, n + 1];
    let next = () => { r.value++; xs[1] + r.value };
    next
}
def grow(n: long) {
    let xs = [n];
    let alias = xs;
    alias += n + 1;
    xs
}
def returned(n: long) {
    let r = { id: n };
    r
}
let a = saved(3);
let b = saved(10);
let xs = grow(4);
let r = returned(11);
println(local(4), " ", calls(3));
println(a(), " ", b(), " ", a());
println(xs, " ", r.id)
