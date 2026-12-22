// flags: --gc=never
// expect-error: lifetime: cannot prove reclamation
// The copy 'f' stores made the region proved around its body before the copy
// was there free a string 'r' still held.
def at(a: [str], k: long) -> str { a[k % a.length] }
let r = { xs: [""] };
let g = "abc";
def f() -> void { r.xs[0] = g; println(at("x,y".split(","), 1)) }
for i in 0..6 { f(); g = "n" + i as str }
println(r.xs);
