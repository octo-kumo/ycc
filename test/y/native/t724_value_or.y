// `a || b` is `a`, or `b` when `a` is empty, where `b` can go where `a` does.
// `a && b` is `a` when it is empty, or `b`. Unrelated types give a bool.
distinct type Fd = long;
let name = ""; let who = "zed"; let n = 0; let f = 0.0; let nan = f / f; let big = 0n; let by = 0 as byte; let u = 0 as u64;
println(name || "anon", " ", who || "anon", " ", name || name || "last", " [", name || "", "]");
println(n || 7, " ", 3 || 7, " ", f || 1.5, " ", nan || 2, " ", -0.0 || 2.5, " ", big || 9n, " ", big || 4, " ", by || 5, " ", u || 6);
println(Fd(0) || Fd(4), " ", name || 5, " ", n || "x", " ", n || true, " ", true || 5);
let hits = 0; def next(s: str) -> str { hits++; s }
println(next("a") || next("b"), hits, " ", next("") || next("c"), hits);
if name || n || who { println("mixed cond") } if name || "" { println("bad") } if !(n || 0) { println("neg") }
while n || f { } println((name || who) && n, " ", (n || 3) + 1, " ", (name || who).length);
let o: str? = none; println(o || name || "x", " ", name || (o || "y"), " ", o || who);
def pick(s: str) -> str { s || "dflt" } println(pick(""), pick("q"));
def rec(k: long) { if k > 3 { return "end" } let s = k > 2 ? "" : ""; s || rec(k + 1) } println(rec(0));
def gen<T>(a: T, b: T) -> T { a || b } println(gen("", "g"), gen(0, 8), gen(0.0, 0.5));
def bl(a: bool, b: bool) { a || b } println(bl(false, true));
let live: [str] = []; for i in 0..3000 { let e = i % 2 ? "k" + i as str : ""; live.push(e || "d" + i as str); if live.length > 3 { live.shift() } } println(live);
let acc = ""; for i in 0..5 { acc = acc || "s" + i as str; acc += "." } println(acc);
let cfg = { host: "", port: 0 }; println(cfg.host || "localhost", ":", cfg.port || 80); let m = {"a": ""}; println(m["a"]! || "mm", " ", m["a"] || "opt");
let label: long | str = n || 12; println(label);
// Dropped, it is control flow when the right side is a call.
who || next("no");
name || next("yes");
n || 5; // expect-warning: the result of '||' is not used
println(hits);

// `&&`
let e = ""; let k = 4;
println(who && "title", " [", e && "title", "] ", k && 9, " ", n && 9, " ", nan && 1.5, " ", 2.5 && 1, " ", 0n && 5n);
println(who && 5, " ", e && 5, " ", k && true, " ", true && k, " ", who && who && "last");
let no: long? = none; let zero: long? = some(0); let five: long? = some(5);
println(zero && five, " ", no && five, " ", five && no, " ", zero && 7, " ", no && 7);
println(who && e || "fallback", " ", k > 3 && "big" || "small");
// As a condition each operand is tested.
if who && k && zero { println("all") } if who && e { println("bad") } if zero && n { println("bad") } if !(who && n) { println("neg") }
hits = 0; println(next("") && next("b"), hits, next("a") && next("b"), hits);
while k && who { k -= 1 } println(k);
def last(i: long) { if i > 3 { return "end" } "x" && last(i + 1) } println(last(0));
def both<T>(a: T, b: T) -> T { a && b } println(both("a", "b"), both(0, 1), both(3, 4));
e && next("no");
who && next("yes");
who && 5; // expect-warning: the result of '&&' is not used
println(hits);
let keep: [str] = []; for i in 0..3000 { let p = i % 2 ? "x" : ""; keep.push(p && "k" + i as str); if keep.length > 3 { keep.shift() } } println(keep);
