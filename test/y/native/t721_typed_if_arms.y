// Where a type is declared, each arm of an if, a match or ?: converts to it.
type Circle = { r: long };
type Square = { side: str };
type Shape = Circle | Square;
type Label = long | str;
type Row = { label: Label, size: float, note?: str };

def literal(x: long) -> Shape { if x > 0 { { r: x } } else { { side: "s" } } }
def names(x: long) -> Shape {
    let c: Circle = { r: 2 };
    let s: Square = { side: "t" };
    x > 0 ? c : s
}
def matched(x: long) -> Shape { match x { 1 => { r: 1 }, 2 => { side: "two" }, _ => { r: 9 } } }
def chain(x: long) -> Label {
    if x == 0 { "zero" } else if x == 1 { 1 } else { x > 5 ? "big" : x }
}
def early(x: long) -> Label {
    if x < 0 { return x < -5 ? "low" : x }
    if x > 2 { x } else { "small" }
}
def numbers(c: bool) -> float { c ? 1 : 2.5 }
def wide(x: long) -> bigint { match x { 0 => 0, 1 => 5n, _ => x } }
def self_call(n: long) -> Label { if n > 3 { "done" } else if n < 0 { n } else { self(n + 1) } }
println(literal(1), literal(0), names(1), names(0), matched(1), matched(2), matched(3));
println(chain(0), " ", chain(1), " ", chain(3), " ", chain(9));
println(early(-9), " ", early(-1), " ", early(1), " ", early(5));
println(numbers(true), " ", numbers(false), " ", wide(0), " ", wide(1), " ", wide(3));
println(self_call(0), " ", self_call(-4));

let two = 2;
let v: Label = match two { 1 => "one", 2 => { let n = two * 10; n }, _ => "many" };
println(v);
let r: Row = { label: two > 1 ? "x" : 4, size: two > 1 ? 3 : 0.5, note: "n" };
println(r.label, " ", r.size);
let bytes_: [byte] = two == 2 ? [1, 2] : [3];
println(bytes_);

let rows: [Row] = [];
rows.push({ label: 1, size: 2 });
rows.unshift(two == 2 ? { label: "a", size: 1, note: "b" } : { label: 2, size: 1 });
rows.insert(1, { label: two == 1 ? 1 : "mid", size: 0.25 });
for row in rows { println(row.label, " ", row.size, " ", row.note ?? "-") }

let kept: [str] = [];
for i in 0..2000 {
    let item: Label = i % 2 ? "s" + i as str : i;
    if let str s = item {
        kept.push(s);
        if kept.length > 3 { kept.shift() }
    }
}
println(kept);
