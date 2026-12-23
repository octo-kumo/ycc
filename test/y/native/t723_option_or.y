// `option || value` is the payload, or the value when it is none; two options
// chain and give an option. t724 has the plain values.
type Circle = { r: long }; type Square = { side: str }; type Shape = Circle | Square;
let no: long? = none; let zero: long? = some(0); let five: long? = some(5);
println(zero || 9, " ", no || 9, " ", no || five || 1, " ", no || no || 1);
let first: long? = no || five; println(first, " ", no || no);
let ns: str? = none; let name = ns || "anon"; println(name + "!");
let fs: float? = none; println(fs || 1, " ", some(2.5) || 1);
let by: byte? = none; println(by || 7);
let shape: Shape? = none; println(shape || { side: "s" }, shape || (five ? { r: 1 } : { side: "q" }));
let flag: bool? = some(false); println(flag || true, " ", no || true, " ", true || no);
let m: {str => long} = {"a": 1}; println(m["a"] || 7, " ", m["b"] || 7);
let hits = 0; def dflt() -> long { hits++; 3 }
println(five || dflt(), " ", hits, " ", no || dflt(), " ", hits);
def find(n: long) -> long? { if n > 2 { some(n) } else { none } }
def g(o: long?) -> long { let a = o || 10; if o { return (o || 20) + a } a }
println(g(some(0)), " ", g(none), " ", find(1) || find(2) || find(3) || -1);
if no || five { println("cond opt") } if no || 0 { println("bad") }
if no || no { println("bad") } while no || no { }
def deep(n: long) { if n > 3 { return some(n) } deep(n + 1) || no }
println(deep(0));
def any_(n: long) { n == 3 || any_(n + 1) } println(any_(0));
def rev(n: long) { let o: long? = n > 2 ? some(n) : none; if n > 2 { return o } o || rev(n + 1) } println(rev(0));
println(none || 4, " ", none || five);
def pickt<T>(a: T?, b: T) -> T { a || b } println(pickt(none, "t"), pickt(some(4), 5));
def truthy<T>(a: T) -> bool { if a { true } else { false } } println(truthy(""), truthy(3), truthy(0.0), truthy(no), truthy("x"));
let live: [str] = []; for i in 0..3000 { let o: str? = i % 3 ? some("k" + i as str) : none; live.push(o || "d" + i as str); if live.length > 3 { live.shift() } } println(live);
let rr: { a: long? } = { a: none }; println(rr.a || 6); rr.a = some(1); println(rr.a || 6);
println(f"[{no || 3}] ", (no || 3) + 1);
// Dropped, both are control flow: the right side is a call.
no || dflt();
flag && dflt();
no || 5; // expect-warning: the result of '||' is not used
println(hits);
