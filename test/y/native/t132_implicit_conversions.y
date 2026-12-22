// Lossless conversions and fitting constants need no cast. Narrowing is
// explicit at every store, including arguments, array elements and returns.
let b = 258 as byte;
println(b);                           // 2
let f: float = 'A';
println(f);                           // 65.000000
let g: float = 3;
println(g);                           // 3.000000
def h(x: float) -> float { x };
println(h(2));                        // 2.000000
println(h('A'));                     // 65.000000
def hb(x: byte) -> long { x + 0 };
println(hb(300 as byte));             // 44
let arr: [byte] = ['a', 'b'];
arr[0] = 300 as byte;
println(arr[0]);                      // 44 (packed store)
let fb: [byte; 2] = ['a'; 2];
fb[1] = 258 as byte;
println(fb[1]);                       // 2
let bb: byte = 'A';
let lf: float = bb;
println(lf);                          // 65.000000
let ll: long = bb;
println(ll);                          // 65
let fx: float = 0.5;
fx = 'B';
println(fx);                          // 66.000000
let by: byte = 'z';
by = 513 as byte;
println(by);                          // 1
def tsum(n: long, s: float) -> float { if (n == 0) { s } else { self(n - 1, n as float) } };
println(tsum(3, 0.5));                // 1.000000 (tail self call)
def depth(n: long) -> float { if (n == 0) { return 0; }; 1.5 + self(n - 1) };
println(depth(2));                    // 3.000000
let cf = def(x: float) -> float { x * 2.0 };
println(cf(3));                       // 6.000000 (closure value call)
let rec = { f: def(x: float) -> float { x } };
println(rec.f(4));                    // 4.000000 (call through a field)
let lit = [1.5, 2];
println(lit[1]);                      // 2.000000 (unannotated literal)
let ml = { "a": 1.5, "b": 2 };
println(unwrap(ml["b"]));             // 2.000000 (map literal value)
let pa: [float] = [];
pa += 1;
pa *= 2;
println(pa[0]);                       // 2.000000 (prepend)
println(pa[1]);                       // 1.000000 (push)
let fl: [float] = [0.5];
let lo = [7, 8];
let cat = fl + lo.map((n) => n as float);
println(cat[2]);                      // 8.000000
let lb: [long] = [1];
let bs1: [byte] = ['a'];
let cat2 = lb + bs1;
println(cat2[1]);                     // 97 ([long] + [byte])
let cat3 = bs1 + lo.map((n) => n as byte);
println(cat3[2]);                     // 8
println(len(cat3));                   // 3
let cons = 3 :: fl;
println(cons[0]);                     // 3.000000
let fa: [float] = [0.5];
fa += lo.map((n) => n as float);
println(fa[2]);                       // 8.000000
let bt: byte = 255;
bt++;
println(bt);                          // 0
let pre = ++bt;
println(pre);                         // 1
let bv = { bt += 300 as byte };
println(bv);                          // 45 (the value stored)
println(bt);                          // 45
def r1() -> float { return 3; };
println(r1());                        // 3.000000
def r2(c: bool) -> float { if (c) { 1 } else { 2 } };
println(r2(false));                   // 2.000000
def rb() -> byte { 300 as byte };
println(rb());                        // 44
let nb = -1 as byte;
println(nb);                          // 255
let ub: byte = 'a';
let ng = -ub as byte;
println(ng);                          // 159
println(-ub);                         // -97 (negation is long arithmetic)
println(1 < 2.5);                     // true
println(2.5 > 2);                     // true
println(1 == 1.0);                    // true
println(2 != 2.0);                    // false
let gf: float = 0.0;
def setg() { gf = 7; };
setg();
println(gf);                          // 7.000000 (global store)
let cv = 0.5;
let setc = def() { cv = 9; };
setc();
println(cv);                          // 9.000000 (captured store)
let o2 = { p: { x: 1.5 } };
o2.p.x = 3;
println(o2.p.x);                      // 3.000000 (nested field)
let g2: [[float]] = [[0.5]];
g2[0][0] = 4;
println(g2[0][0]);                    // 4.000000 (nested element)
let rx = { x: 1.5 };
rx.x += 1;
println(rx.x);                        // 2.500000
let fe: [float] = [1.0];
fe[0] += 1;
println(fe[0]);                       // 2.000000
let fx2: [float; 2] = [1, 2];
println(fx2[1]);                      // 2.000000 (fixed literal adopts)
let fr: [float] = [5; 3];
println(fr[2]);                       // 5.000000 ([v; n] adopts)
let bs: [byte] = [];
bs += [104b, 300 as byte];
println(bs[1]);                       // 44 (+= packs)
let m: { str => float } = {};
m["a"] = 3;
println(unwrap(m["a"]));              // 3.000000
let pf = 0.0;
let pp = &pf;
*pp = 3;
println(pf);                          // 3.000000
