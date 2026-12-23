// A case to text and back, methods on what every case shares.
enum S(name: str) { A, B { k: long } }
enum Color { Red, Green, Blue }
enum Setting { Off, On { level = 3, color = Color.Blue }, Need { x: long } }
type C = Color;
def (s: S) hi() { "hi " + s.name }
let s = S.A { name: "q" };
println(s.hi()); if s is S.A { println(s.hi(), s.name, s.name()) }
println(s.name(), " ", Color.Red.name(), " ", Setting.On.name(), " ", S.B { name: "u", k: 2 }.name());
for w in ["Red", "Blue", "red", ""] { println(w to Color) }
println("On" to Setting, "Need" to Setting, "Off" to C);
let c = ("Green" to Color) ?? Color.Red;
println(c.name(), " ", c as str);
if let some(x) = "Blue" to Color { println(x == Color.Blue) }
def nm(c: C) { c.name() }
println(Color.cases.map(nm), Color.cases.map(c => c.name().length));
let o: Color? = some(Color.cases[1]); println(o?.name());
if c is Color.Red | Color.Green { println(c.name()) }
match s { S.B b => println(b.name()), S.A a => println(a.name(), a.name) }
