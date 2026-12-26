def add_f32(a: f32, b: f32) compute pure total -> f32 { a + b }
def saxpy_k(i: long, a: f32, x: [f32], y: [f32]) compute -> void {
    y[i] = a * x[i] + y[i];
}
def make_scaled(n: long) pure total -> [long] {
    let out: [long] = [];
    for i in 0..n { out += i * 2; };
    out
}
def bounded_sum(xs: [long]) compute pure total -> long {
    let s = 0;
    for i in 0..len(xs) { s += xs[i]; };
    s
}
def inc_local(x: long) pure total -> long { x + 1 }

// Fused named pure+total callback pipeline.
let xs = [1, 2, 3, 4];
let res = xs.map(inc_local).reduce((a, b) => a + b, 0);

// Dead pure+total call eliminated.
add_f32(1.0, 2.0);
inc_local(99);

let a: [f32] = [1.0, 2.0, 3.0];
let b: [f32] = [10.0, 20.0, 30.0];
for i in 0..len(a) { saxpy_k(i, 2.0, a, b); };
println("res=", res, " sum=", bounded_sum(xs), " b=", b[0] as long, " ", b[1] as long, " ", b[2] as long);
println("scaled=", len(make_scaled(4)));
