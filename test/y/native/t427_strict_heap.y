// flags: --gc=auto -W heap
import regex;
// Loops whose allocations do not escape become regions (t433_auto_region.y);
// these escape or run in an escaping def, so the report names them.
// The heap report names every allocation that repeats with nothing to free it
//; what runs a bounded number of times draws
// nothing, and the binary is the one a plain compile writes.

// Once: a top-level allocation, a def the top level calls once, a thread.
let table = [1, 2, 3];
def setup() -> { n: long, tag: str } { { n: len(table), tag: "t" + len(table) as str } }
let cfg = setup();
def worker() { println([cfg.n].length); }
let t = spawn(worker);
join(t);
let t2 = spawn(() => { println("spawned " + cfg.tag); });
join(t2);

// In a loop: every kind of site.
let total = 0;
let big = 1n;
for i in 0..3 {
    let a = [i, i + 1]; // expect-warning: heap: this array literal repeats in a loop, and nothing frees it
    let z = [0; 4]; // expect-warning: heap: this array repeats in a loop, and nothing frees it
    let r = { x: i }; // expect-warning: heap: this record literal repeats in a loop, and nothing frees it
    let m = { "k": i }; // expect-warning: heap: this map literal repeats in a loop, and nothing frees it
    let s = "n" + i as str; // expect-warning: heap: this string concatenation repeats in a loop, and nothing frees it // expect-warning: heap: this conversion repeats in a loop, and nothing frees it
    let b = a + z; // expect-warning: heap: this array concatenation repeats in a loop, and nothing frees it
    let c = b[0:2]; // expect-warning: heap: this slice repeats in a loop, and nothing frees it
    let parts = "a,b".split(","); // expect-warning: heap: the call to '.split' repeats in a loop, and nothing frees it
    big = big * 3n; // expect-warning: heap: this bigint arithmetic repeats in a loop, and nothing frees it
    total += r.x + unwrap(m["k"]) + c.length + parts.length + s.length;
}
println(total);
println(big);

// A closure: a def that captures a local is made where it is written.
def closures() -> long {
    let t = 0;
    let bumps: [(long) -> long] = [];
    for i in 0..3 {
        def bump(x: long) -> long { x + i } // expect-warning: heap: this closure repeats in a loop, and nothing frees it
        def plain(x: long) -> long { x * 2 }
        bumps.push(bump);
        t += bump(1) + plain(i);
    };
    t
}
println(closures());

// A string `+=` grows one value in place -- unless something defeats that.
type Buf = { s: str };
def appends() -> long {
    let own = "";
    let read = "";
    let held = "";
    let b: Buf = { s: "" };
    let peek = () => { held.length };
    let seen = 0;
    for i in 0..3 {
        own += "a";
        read += "b";
        seen += read.length;
        b.s += "c";
        held += "d";
    };
    own.length + seen + b.s.length + peek()
}
for i in 0..2 { println(appends()); }

// An option is a box: `some` allocates, and so does a call handing one back.
def find(xs: [str], w: str) -> str? {
    let r: str? = none;
    foreach (x in xs) { if (x == w) { r = some(x) }; };
    r
}
for i in 0..2 { println(find(["p" + i as str], "p0") != none); }
let re_res = regex.compile("[0-9]+");
if let { error: _ } = re_res { exit(1); };
let re = (re_res as { value: regex.Re }).value;
for i in 0..2 { println(regex.search(re, "ab 12") != none); } // expect-warning: heap: the call to 'search' repeats in a loop, and nothing frees it

// In a def that repeats: why it does.
def fact(n: long) -> [long] {
    if (n == 0) { [1] } else { fact(n - 1) + [n] } // expect-warning: heap: this array literal repeats: 'fact' is recursive, and nothing frees it // expect-warning: heap: this array concatenation repeats: 'fact' is recursive, and nothing frees it // expect-warning: heap: this array literal repeats: 'fact' is recursive, and nothing frees it
}
def label(i: long) -> str { "#" + i as str }
def inner() -> [long] { [7] }
def outer() -> long { inner()[0] }
def cb(x: long) -> str { x as str } // expect-warning: heap: this conversion repeats: 'cb' is used as a function value, and nothing frees it
println(fact(3));
for i in 0..2 { println(label(i)); println(outer()); }
let xs = [4, 5];
let ys = xs.map(cb);
// The printed array dies on return. A retained array still needs a warning.
xs.foreach((e) => { println([e]); });
let retained: [[long]] = [];
xs.foreach(e => { retained += [e]; }); // expect-warning: heap: this array literal repeats: a function literal is passed as a value, and nothing frees it
println(ys);
