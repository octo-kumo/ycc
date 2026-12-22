// `if let` against the rest of the language: every pattern a match arm
// takes, every subject the language can produce an option from, and the
// statement forms it sits inside -- loops, closures, `match` arms, a
// `return`, a function's value.
type Leaf = { tag: str, n: long };
type Cfg = { port: long, host: str };
type Rect = { w: long, h: long };
type Named = { label: str, w: long };
type Shape = Rect | Named;
type Holder = { leaf: Leaf?, cfg: Cfg? };

let table: {str => long} = { "a": 1 };
let node: Holder = { leaf: some({ tag: "L", n: 4 }), cfg: some({ port: 8, host: "h" }) };
let bare: Holder = { leaf: none, cfg: none };
let text: str = "  Trim  Me  ";
let nums: [long]? = some([5, 6, 7]);
let lf: Leaf = { tag: "L", n: 5 };
let leaves: [Leaf?] = [some({ tag: "A", n: 1 }), none, some({ tag: "B", n: 2 })];
let slots: [long?] = [some(1), none, some(3)];
let counter = 0;

def counted() -> long? { counter = counter + 1; some(counter) };
def deep() -> { cfg: Cfg? }? { some({ cfg: some({ port: 80, host: "wrap" }) }) };
def optional(p: long?) -> long { if let some(v) = p { v } else { -1 } };
def worker() -> long? { some(4) };

// every subject shape, one line each
if let some(v) = table["a"] { println("map ", v) } else { println("map none") };
if let some(v) = table["zz"] { println("map ", v) } else { println("map none") };
if let some(rec) = node.leaf { println("field ", rec.tag) } else { println("field none") };
if let some(rec) = bare.leaf { println("field ", rec.tag) } else { println("field none") };
if let some(c) = node.cfg { println("nested ", c.port, " ", c.host) } else { println("nested none") };
if let some(arr) = nums?.[0:2] { println("slice ", len(arr)) } else { println("slice none") };
if let some(rec) = leaves[2] { println("element ", rec.tag) } else { println("element none") };
println("param ", optional(some(6)), " ", optional(none));
if let some(v) = counted() { println("call ", v) } else { println("call none") };
println("calls ", counter);
if let some(c) = deep()?.cfg { println("propagated ", c.host) } else { println("propagated none") };
if let some(h) = node.cfg?.host { println("chained ", h.length) } else { println("chained none") };
if let some(h) = bare.cfg?.host { println("chained ", h) } else { println("chained none") };
let th = spawn { worker() };
if let some(v) = join(th) { println("thread ", v) } else { println("thread none") };

// every pattern a match arm takes
if let Leaf { n: k } = lf { println("destructure ", k) } else { println("destructure none") };
if let Leaf { tag: t } = lf { println("value ", t) } else { println("value none") };
if let "L" = lf.tag { println("literal str") } else { println("literal str no") };
if let "Q" = lf.tag { println("literal str") } else { println("literal str no") };
if let 5 = lf.n { println("literal long") } else { println("literal long no") };
if let true = lf.n > 1 { println("literal bool") } else { println("literal bool no") };
let sh: Shape = { label: "sq", w: 3 };
if let Named s = sh { println("union ", s.label, " ", s.w) } else { println("union other") };
if let Rect r = sh { println("union ", r.h) } else { println("union other") };
if let Rect { h: hh } = sh { println("union ", hh) } else { println("union other") };
if let some() = slots[1] { println("some() hit") } else { println("some() miss") };
if let some() = slots[0] { println("some() hit") } else { println("some() miss") };
if let some(v) = slots[1] { println("some ", v) } else { println("no value") };
if let none = some(1) { println("bare none hit") } else { println("bare none miss") };

// the subject is read once, whatever the pattern and however it fails
let hits = 0;
def once() -> long? { hits = hits + 1; if (hits < 3) { some(hits) } else { none } };
if let 2 = once()! { println("two") } else { println("not two") };
if let some(v) = once() { println("got ", v) } else { println("nothing") };
println("hits ", hits);

// as a value: a function's tail, an argument, an f-string field
def first_or(o: long?, alt: long) -> long {
    if let some(v) = o { v } else { alt }
};
println(first_or(some(9), 0), " ", first_or(none, 0));
let inline = if let some(c) = node.cfg { c.port } else { -1 };
println(inline);
println(f"{(if let some(c) = node.cfg { c.host } else { "-" })}");
let nested = if let some(rec) = node.leaf { rec.n + if let some(v) = slots[0] { v } else { 0 } } else { -1 };
println(nested);

// in a return, and inside a loop's body
def find(o: long?) -> long {
    if let some(v) = o { return v * 10 };
    -1
};
println(find(some(4)), " ", find(none));
let total = 0;
let i = 0;
while (i < len(slots)) {
    if let some(v) = slots[i] { total = total + v };
    i = i + 1;
};
println("total ", total);
for k in 0..len(slots) {
    if let some(v) = slots[k] { total = total + v }
};
foreach (e in slots) {
    if let some(v) = e { total = total + v } else { total = total + 100 }
};
println("total ", total);
foreach (e in leaves) {
    if let some(rec) = e { total = total + rec.n }
};
println("total ", total);

// inside a closure, over a captured option, sharing the write out
let outer: long? = some(3);
let seen = 0;
let look = def() -> long {
    if let some(v) = outer { seen = seen + v };
    seen
};
println(look(), " ", look(), " ", seen);

// inside a match arm, and a match inside `if let`
let shapes: [Shape] = [];
shapes += { w: 1, h: 2 };
shapes += { label: "n", w: 3 };
foreach (s in shapes) {
    match s {
        Named n => {
            if let some(w) = counted() { println("arm ", n.label, " ", w) } else { println("arm none") }
        },
        _ => println("arm other")
    }
};
println(match table["a"]! { 1 => "one", _ => "other" });
if let some(v) = table["a"] { println(match v { 1 => "one", _ => "other" }) };

// the binding is scoped to the body only
let same = "outer";
if let some(v) = slots[0] { println("body ", v, " ", same) };
println("after ", same);

// the arms may disagree: the `if` is then void, which a `let` would refuse,
// but as a statement it only matters which arm runs
if let some(v) = slots[0] { println("first ", v) } else { println("first arm") };
if let some(v) = slots[1] { println("second ", v) } else { println("second arm") };