// JSON for types that hold themselves, alone and through each other.
import json;
enum Expr { Num { v: long }, Add { l: Expr, r: Expr }, Neg { e: Expr }, Nil }
type Tree = { name: str, kids: [Tree] };
type A = { b: B?, n: long };
type B = { a: A?, m: {str => B} };
enum Col { Red, Blue }
def ev(e: Expr) -> long { match e { Num { v } => v, Add { l, r } => ev(l) + ev(r), Neg { e: x } => -ev(x), Nil => 0 } }
let e: Expr = Expr.Add { l: Expr.Num { v: 3 }, r: Expr.Neg { e: Expr.Add { l: Expr.Nil, r: Expr.Num { v: 1 } } } };
let t = json.stringify(e);
println(t, ev(e));
def dec(s: str) {
    match json.parse(s) { { value } => match json.decode<Expr>(value) { { value: v } => println(ev(v)), { error } => println(error.path, ": expected ", error.expected) }, _ => println("syntax") }
}
dec(t);
dec("{\"Add\":{\"l\":\"Nil\",\"r\":{\"Neg\":{\"e\":{\"Num\":{\"v\":\"x\"}}}}}}");
dec("{\"Add\":{\"l\":\"Nil\",\"r\":{\"Neg\":{\"e\":\"Nope\"}}}}");
let tr: Tree = { name: "r", kids: [{ name: "a", kids: [] }, { name: "b", kids: [{ name: "c", kids: [] }] }] };
println(json.stringify(tr));
match json.decode<Tree>(json.encode(tr)) { { value } => println(json.stringify(value) == json.stringify(tr)), { error } => println(error) }
let a: A = { b: some({ a: some({ b: none, n: 2 }), m: {} }), n: 1 };
println(json.stringify(a));
match json.decode<A>(json.encode(a)) { { value } => println(json.stringify(value)), { error } => println(error) }
println(json.stringify(json{ c: Col.Red, d: [Col.Blue, Col.Red], e: { x: Expr.Num { v: 2 } } }));
def loop(n: long) { let s = 0; for i in 0..n { let j = json.encode<Expr>(Expr.Add { l: Expr.Num { v: i }, r: Expr.Nil }); match json.decode<Expr>(j) { { value } => { s += ev(value) }, _ => {} } } s }
println(loop(1000));
