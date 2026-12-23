// Alternatives, guards, constants, nesting, bare case names and tuples.
enum Color { Red, Green, Blue }
enum Node(line: long) { Id { v: str }, Bin { op: str, l: Node, r: Node }, Num { n: long }, Break }
const LIMIT = 10;
def f(c: Color) { match c { Red => 1, Green | Blue => 2 } }
println(f(Color.Red), f(Color.Blue));
def g(n: long) -> str { match n { 0 => "zero", 1 | 2 | 3 => "few", LIMIT => "limit", _ if n < 0 => "neg", _ if n > 100 && n % 2 == 0 => "big even", _ => "many" } }
println([0, 2, 10, -4, 102, 103].map(g));
def h(o: Color?) -> str { match o { some(Red) => "r", some(Green) => "g", some(Color.Blue) => "b", none => "-" } }
println(h(some(Color.Red)), h(some(Color.Blue)), h(none));
def fold(n: Node) -> str {
    match n {
        Bin { op: "+", l: Num { n: a }, r: Num { n: b } } => (a + b) as str,
        Bin { op, l: Num { n: 0 } } if op == "*" => "0",
        Id { v } | Bin { l: Id { v } } => v,
        Bin { op, l, r } => f"({fold(l)}{op}{fold(r)})",
        Num x => x.n as str,
        Break => "break"
    }
}
let line = 1;
def num(n: long) -> Node { Node.Num { line: 0, n } }
let a = num(1); let b = num(2);
println(fold(Node.Bin { line, op: "+", l: a, r: b }), " ", fold(Node.Bin { line, op: "*", l: num(0), r: b }), " ", fold(Node.Bin { line, op: "-", l: Node.Id { line, v: "q" }, r: b }), " ", fold(Node.Bin { line, op: "-", l: a, r: b }), fold(Node.Break { line }));
def t(p: (long, str)) -> str { match p { (0, s) => "zero " + s, (n, "x") => f"x{n}", (n, s) if n > 5 => f"{s}>{n}", (_, _) => "other" } }
println(t((0, "a")), t((3, "x")), t((9, "k")), t((1, "k")));
def b2(b: bool, c: bool) -> long { match (b, c) { (true, _) => 1, (false, true) => 2, (false, false) => 3 } }
println(b2(true, false), b2(false, true), b2(false, false));
let want = 3; println(match 3 { (want) => "same", _ => "no" });
if let some(Green) = some(Color.Green) { println("green") } else if want == 3 { println("three") }
if let some(Green) = some(Color.Red) { println("green") } else if want == 3 { println("three") }
def r(p: { x: long, y: { z: long } }) { match p { { x: 1, y: { z } } => z, { x, y: { z: 2 } } => x * 100, _ => 0 } }
println(r({ x: 1, y: { z: 5 } }), r({ x: 4, y: { z: 2 } }), r({ x: 4, y: { z: 3 } }));
println(Color.Red is Red, a is Num | Id);
