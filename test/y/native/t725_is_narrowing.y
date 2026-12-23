// `x is T` tests which member a union holds. A test proves the variable's type
// where it held: the branch, the rest of `&&`, `||` and `?:`, and what follows
// an `if` that left the block.
type Id = { v: str };
type Num = { n: long };
type Call = { f: str, args: [Expr] };
type Expr = Id | Num | Call;
let id: Expr = { v: "x" }; let one: Expr = { n: 1 }; let nine: Expr = { n: 9 };
let call: Expr = { f: "g", args: [one, id] };

def show(e: Expr) -> str {
    if e is Id { return "id " + e.v }
    if e is Num && e.n > 5 { return "big " + e.n as str }
    if !(e is Call) { return "small " + e.n as str }
    e.f + "/" + e.args.length as str
}
println(show(id), ", ", show(nine), ", ", show(one), ", ", show(call));
def count(e: Expr) -> long { e is Call ? e.args.length : 0 }
println(count(id), count(call));

// Several members, and what is left of them.
def kind(e: Expr) -> str {
    if e is Id | Num { return e is Num ? "n" + e.n as str : "i" + e.v }
    "c" + e.f
}
def same(e: Expr) -> str {
    if e is Id || e is Num { return e is Id ? e.v : e.n as str }
    e.f
}
println(kind(id), kind(one), kind(call), " ", same(id), same(one), same(call));

// `match` on a variable narrows it, and one after a test covers the rest.
def arms(e: Expr) -> str {
    if e is Num { return "num" }
    match e { Id => "id " + e.v, Call => "call " + e.f }
}
println(arms(one), ", ", arms(id), ", ", arms(call));

// Scalars, and options of a union.
def size(v: long | str) -> long { v is str ? v.length : v * 2 }
println(size("abc"), size(21));
def part(e: Expr?) -> str {
    if e && e is Call { return e.f }
    if !e { return "none" }
    if e is Id | Call { return e is Id ? e.v : "call" }
    e.n as str
}
println(part(none), part(some(id)), part(some(nine)), part(some(call)));
def text(v: long?) -> str { if v is long { return "long " + v as str } "nothing" }
println(text(some(0)), ", ", text(none));

// A write ends what was known, and may start it again.
type Cons = { head: long, tail: List };
type Nil = { nil: bool };
type List = Cons | Nil;
def total(l: List) -> long { let sum = 0; while l is Cons { sum += l.head; l = l.tail } sum }
def last(l: List) -> long { let v = 0; while true { if !(l is Cons) { break } v = l.head; l = l.tail } v }
let end: List = { nil: true }; let two: List = { head: 1, tail: { head: 2, tail: end } };
println(total(two), last(two), total(end));
let odd = 0; for e in [id, one, nine, call] { if !(e is Num) { continue } odd += e.n } println(odd);
def bump(n: long?) -> long { if n { n = some(n + 1); if n { return n } } 0 }
println(bump(some(4)), bump(none));

// It still fits where the whole union or option goes, and compares with it.
def whole(e: Expr) -> str { if e is Id { let copy: Expr = e; let list: [Expr] = [e, one]; return show(e) + show(copy) + show(list[0]) } "" }
println(whole(id));
def either(a: Expr, b: Expr) -> Expr { let c = a is Id ? a : b; if a is Id { println(a == c, a == b) } c }
println(either(id, one));

// Stores go through a narrowed name.
type Box = { v: long };
def store(r: Box?, m: {str => long}?, a: [long]?) -> str {
    if !r || !m || a == none { return "none" }
    r.v = 5; r.v += 2; r.v++; m["k"] = 3; a[0] = 9; a[0] += 1; a[1]++; a.push(7);
    r.v as str + " " + m["k"]! as str + " " + a as str
}
println(store(some({ v: 1 }), some({ "k": 1 }), some([1, 2])), " ", store(none, none, none));
def rename(e: Expr) -> Expr { if e is Id { e.v = "y"; e.v += "z" } e }
println(rename({ v: "x" }));

// A closure or `defer` block sees the narrowed type of a variable nothing writes.
def later(e: Expr) -> long { if e is Num { defer { println("bye ", e.n) } let get = () => e.n; return get() + 1 } 0 }
println(later(nine));
def saved(e: Expr) -> void { if e is Num { defer println("was ", e.n); e = { v: "gone" }; println(e) } }
saved(one);

// Arrays, maps and scalars.
type Longs = [long];
type Counts = {str => long};
type Value = long | str | Longs | Counts | float;
def value(v: Value) -> str {
    if v is Longs { v.push(4); v[0] += 1; let t = 0; for x in v { t += x } return v.length as str + ":" + t as str }
    if v is Counts { v["z"] = 9; return v.length as str + (v["z"] ?? 0) as str }
    if v is float { return (v * 2.0) as str }
    v is str ? v[0:2] + v.length as str + v.upper() : (v + 1) as str
}
println(value([1, 2]), " ", value({ "a": 1 }), " ", value(1.5), " ", value("hello"), " ", value(41));
def arm(v: Value) -> str { match v { Longs xs => "list" + xs.length as str, Counts m => "map" + m.length as str, str => v, _ => "num" } }
println(arm([1, 2, 3]), " ", arm({ "a": 1, "b": 2 }), " ", arm("s"), " ", arm(0.5));
if let Longs got = ([7] as Value) { println(got[0]) }

// `is` is an ordinary name everywhere else.
let is = 3;
let three = is
println(is + three);
def twice(is: long) -> long { is * 2 } println(twice(is));

// The step of a `for` runs under its condition.
type Link = { v: long, next: Link? };
let chain: Link? = none; for i in 0..4 { chain = some({ v: i, next: chain }) }
for (let n = chain; n; n = n.next) { if n.v == 2 { continue } print(n.v, " ") } println();
