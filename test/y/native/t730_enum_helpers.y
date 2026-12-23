// What an enum offers besides its cases: names, cases, name(), `to`, a case as
// a default, and all of it through another name for the type.
enum Color { Red, Green, Blue }
enum Setting { Off, On { level = 3, color = Color.Blue } }
type C = Color;
def f(c: Color = Color.Red, n = 1) { println(c, n) }
f();
f(Color.Blue);
f(n: 5);
def g(c = Color.Green, s = Setting.On) { println(c, " ", s) }
g(); g(Color.Red, Setting.Off);
type P = { x: long };
def (p: P) paint(c = Color.Blue) { println(p.x, c) }
let p: P = { x: 3 }; p.paint(); p.paint(Color.Red);
def rec(n: long, c = Color.Red) -> void { println(n, c); if n > 0 { self(n - 1) } }
rec(1, Color.Blue);
{ def inner(c = Color.Green) { println(c) } inner() }
println(C.Red, " ", C.Red == Color.Red);
println(Color.names, C.names, Color.cases, Setting.cases);
for n in Color.names { println(n) }
println(join(Color.names, "|"), Color.cases.map(c => c as str + "!"));
def pick(c: C) { match c { C.Red => 1, C.Green => 2, Color.Blue => 3 } }
println(Color.cases.map(pick));
println("x" == Color.Red.name());
