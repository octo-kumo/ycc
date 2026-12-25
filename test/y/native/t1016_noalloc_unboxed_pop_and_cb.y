// Regression: vbug_108 (unboxed pop/shift/peek/discard in noalloc) and vbug_105 (noalloc field/alias callbacks)
def f(xs: [long]) noalloc -> long {
    let h = is_some(xs.peek());
    let a = xs.pop()!;
    let b = xs.shift()!;
    xs.pop();
    if (h) { a + b } else { 0 }
}
let xs = [10, 20, 30, 40];
println(f(xs));

type Holder = { cb: (long) noalloc -> long };
def inc(x: long) noalloc -> long { x + 1 }
let h: Holder = { cb: inc };
let cb_alias: (long) noalloc -> long = inc;
let nums = [1, 2, 3];
let s1 = nums.reduce((acc: long, x: long) => acc + h.cb(x), 0);
let s2 = nums.reduce((acc: long, x: long) => acc + cb_alias(x), 0);
println(f"{s1} {s2}");
