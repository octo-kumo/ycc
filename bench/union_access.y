// Run directly with ./ynew run bench/union_access.y. Timings vary, so this
// probe stays outside the deterministic-output programs in bench/y.
// Each loop reads the same field of the same record 20 million times.
// Inspect the loop bodies with ./ynew --emit=asm bench/union_access.y.
type A = { a: long, z: long };
type B = { b: long, z: long };
type D = { z: long, zz: long };
type U = A | B;
type V = A | D;
def common(x: U) -> long {
    let s = 0;
    for i in 0..20000000 { s += x.z; };
    s
}
def dispatch(x: V) -> long {
    let s = 0;
    for i in 0..20000000 { s += x.z; };
    s
}
def narrow(x: V) -> long {
    let s = 0;
    match x {
        A a => { for i in 0..20000000 { s += a.z; }; },
        D => {}
    };
    s
}
let a: A = { a: 4, z: 7 };
let t = clock_us();
let x = common(a);
let u = clock_us();
let y = dispatch(a);
let v = clock_us();
let z = narrow(a);
let w = clock_us();
println("checksum ", x + y + z, " (expected 420000000)");
println("same offset ", u - t, " us, conflicting offsets ", v - u, " us, narrowed ", w - v, " us");
