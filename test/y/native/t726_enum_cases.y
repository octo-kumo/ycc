// A case without fields needs no braces and is one fixed value: it compares,
// hashes and prints as itself. Fields in parentheses belong to every case.
enum Color { Red, Green, Blue }
let c = Color.Red;
println(c, " ", c == Color.Red, " ", c != Color.Green, " ", [Color.Red] == [Color.Red], " ", Color.Blue in [Color.Red, Color.Blue], f" {c}", " ", c as str);
def short(c: Color) -> str { match c { Color.Red => "r", Color.Green => "g", Color.Blue => "b" } }
println(short(c), short(Color.Green), short(Color.Blue));
def next(c: Color) -> Color { if c == Color.Red { Color.Green } else if c == Color.Green { Color.Blue } else { Color.Red } }
println(next(c), next(next(c)), next(next(next(c))) == c);
let some_color: Color? = some(Color.Green); println(some_color, " ", some_color == some(Color.Green), " ", some_color == some(Color.Red));
let list: [Color] = [Color.Red, Color.Green]; list += Color.Blue; println(list, list.index(Color.Blue));

// As map keys.
let count: {Color => long} = {};
for i in 0..200 { let k = i % 3 == 0 ? Color.Red : Color.Blue; count[k] = (count[k] ?? 0) + 1 }
println(count, " ", count[Color.Green], " ", Color.Blue in count, " ", keys(count));

// Shared fields come first in every case, and are read through the enum.
enum Node(line: long, col: long, eid = 0) {
    Id { v: str },
    Break,
    Bin { op: str, l: Node, r: Node, prec: float = 1.5, tag?: str },
}
let line = 3; let col = 4;
let a = Node.Id { line: 1, col: 2, v: "x" };
let b = Node.Bin { op: "+", l: a, r: Node.Break { line, col }, line: 1, col: 5, prec: 2.0 };
println(b.line, b.eid, " ", Node.Break { line, col }, " ", a);
if b is Node.Bin { println(b.op, " ", b.prec, " ", b.tag, " ", b.r.col) }
b.eid = 9; println(b.eid);
def size(n: Node) -> long { match n { Node.Bin b => size(b.l) + size(b.r) + 1, Node.Break => 100, Node.Id => 10 } }
println(size(b));

// Defaults of each kind; a case whose fields all have one can go bare.
enum Setting { Off, On { level = 3, ratio = -0.5, name = "std", loud = false, key = 'k', big = 12n } }
println(Setting.On, " ", Setting.On { level: 7, big: 1n }, " ", Setting.Off);
let first = Setting.On; let second = Setting.On;
if first is Setting.On { first.level = 8 }
println(first is Setting.On ? first.level : 0, second is Setting.On ? second.level : 0);

// Comparing with a case narrows like `is`.
enum Step { Stop, Go { by: long } }
def run(s: Step) -> long { if s == Step.Stop { return 0 } s.by }
println(run(Step.Stop), run(Step.Go { by: 6 }));

// `{ x }` after a case is its field, or the block where one follows.
enum Box { None, Full { v: long } }
let v = 7; let full = Box.Full { v };
def pick(b: Box) -> long { if b == Box.None { v } else { -v } }
println(full, pick(Box.None), pick(full));
if (Box.Full { v }) is Box.Full { println("paren") }
let flag = { on: true }; while flag.on { flag.on = false } if flag.on {} else { println("off") }

// Rewritten many times, a fixed value costs no memory.
let at = Color.Red; for i in 0..100000 { at = next(at) } println(at);
def deep(n: long) -> Step { n == 0 ? Step.Stop : deep(n - 1) } println(deep(1000));

// Generic and unannotated parameters take the enum from a bare case.
def first<T>(xs: [T], d: T) -> T { xs.length > 0 ? xs[0] : d }
println(first([Color.Green], Color.Red), first<Color>([], Color.Red), [Color.Green, Color.Red].map(c => c == Color.Red));
def is_red(c) { c == Color.Red } println(is_red(Color.Red), is_red(Color.Blue));

// More than one tag-width of consecutive fieldless cases. Every identity
// stays distinct and none can pass a payload descriptor check.
enum Token { A, B, C, D, E, F, G, H, I, J, K, L, Data { value = 1 } }
let tokens = Token.cases;
for i, token in tokens {
    assert (token is Token.Data) == (i == 12);
    for j, other in tokens { assert (token == other) == (i == j) }
}
