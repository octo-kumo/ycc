// typeof, printing records and function values, and def shadowing
let m = { a: 1, b: "hi", c: true, d: 2.5 };
println(m);
println(typeof(m));

def add(a: long, b: long) -> long { a + b };
println(add);
println(typeof(add));

println(typeof(1));
println(typeof(2.5));
println(typeof(true));
println(typeof("x"));
println(typeof([1, 2, 3]));

// a record holding a function (annotated so the VM prints the same type:
// the VM has no return-type inference and would print `<inferred>`)
let rec = { n: 7, f: def(x: long, y: long) -> long { x * y } };
println(rec);
let g = rec.f;
println(g(6, 7));
println("via field = " + ((rec.f)(3, 4)));

// a later definition shadows an earlier one, exactly as in the VM
def dup(x: long) -> long { x + 1 };
def dup(x: long) -> long { x + 100 }; // expect-warning: 'dup' is declared more than once; the last declaration counts (the earlier one at line 25)
println(dup(1));
