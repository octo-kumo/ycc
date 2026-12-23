// flags: --gc=never
// Strings freed when their owner is overwritten, or goes out of scope. The
// lifetime suite runs this program under --gc=poison too, where a string freed
// too early does not survive to be printed.
def shapes() -> void {
    let s = "";
    for i in 0..5 { s += i as str }
    let t = "";
    for i in 0..5 { t = t + i as str }
    let last = "";
    for i in 0..5 { last = i as str }
    println(s, " ", t, " ", last);
}
shapes();

def name(i: long) -> str { "n" + i as str }
def put(d: [str], s: str) -> void { d += s }
def at(a: [str], k: long) -> str { a[k % a.length] }

// arrays: kept to the end, set in place, used as a queue
let kept: [str] = [];
for i in 0..3 { kept.push(i as str); kept += name(i); put(kept, (i * i) as str) }
println(kept);
let ring = ["", "", ""];
for i in 0..9 { ring[i % 3] = i as str }
println(ring);
let q: [str] = [];
for i in 0..6 { q.push(name(i)); if q.length > 2 { println(q.shift()!) } }
println(q);

// two arrays that keep everything they are given may keep the same string
let a: [str] = [];
let b: [str] = [];
for i in 0..3 { let s = i as str; a += s; b += s }
println(a, b);

// what still uses a string after its owner let go of it has a copy
let g = "abc";
for i in 0..3 {
    let was = g;
    let box = { s: g, n: 1 };
    g = "z" + i as str;
    println(was, box.s, g);
}
let p = "";
for i in 0..3 { g += i as str; p = g[:]; g += "x"; println(p) }

// an owner that is given a new string next has handed its old one over
let words: [str] = [];
let cur = "";
def flush() -> void { if cur.length > 0 { words.push(cur); cur = "" } }
for c in "ab,cd,,e" { if c == ',' { flush() } else { cur += c } }
words.push(cur);
cur = "";
println(words);
def split_on(s: str, sep: byte) -> [str] {
    let out: [str] = [];
    let w = "";
    for c in s { if c == sep { out.push(w); w = "" } else { w = w + c } }
    out.push(w);
    out
}
for i in 0..2 { println(split_on("a b" + i as str, ' ')) }
let older = "";
for i in 0..4 { older = cur; cur = older + i as str }
println(older, " ", cur);

// a function's own string, handed out at the end and early
def digits(k: long) -> str {
    let o = "a";
    for i in 0..k { o += i as str }
    if k > 2 { return o }
    o
}
let d = "";
for i in 0..5 { d = digits(i) + "!"; println(d) }

// freed by a call among the arguments, and by one in the condition
def next(i: long) -> str { g = "y" + i as str; "k" }
def pair(a: str, b: str) -> str { a + b }
let h = "";
for i in 0..3 { h = pair(g, next(i)); println(h, g + next(i + 5)) }

// `a + b + c + d` is joined at once: each part waits for the ones after it
for i in 0..3 { g = i as str; println("<" + g + next(i) + ">", g + next(i) + g + next(i + 1)) }

// a helper that only reads its array serves owned and borrowed ones
for i in 0..4 { ring[i % 3] = at(ring, i) + at("x,y".split(","), i) }
println(ring);

// a long run stays small: every string here is freed
let sum = 0;
for i in 0..200000 { d = name(i); ring[i % 3] = i as str; sum += d.length + ring[0].length }
println(sum);
