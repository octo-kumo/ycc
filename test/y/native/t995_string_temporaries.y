let calls = "";
def mark(s: str) -> str { calls += s; s }
def fixed() -> [long; 2] { calls += "!"; [1; 2] }
println(len(fixed()), " ", "é\x00".length, " ", len(b"a\x00b"));
println(2 + 3 + mark("a") + 'B' + mark("c") + true + 42);
println(join([mark("d"), join([mark("e"), mark("f")], mark("/")),
    { let part = mark("g"); part }], mark(":")));
println(calls);
let text = "x" + 'A' + (0 as byte) + "y";
println(text.length, " ", text[2] + 0);

def build() -> str {
    let s = "";
    let saved = "";
    for i in 0..20 {
        if s.length == 10 { saved = s }
        s += "x";
    }
    saved + "/" + s
}
println(build());

def branches(n: long) -> str {
    let s = "";
    for i in 0..n {
        if len(s) != i || s.length != i { exit(1) }
        if i == 0 { s += "a" }
        else if i % 2 == 0 { s += "b" }
        else { s += "c" }
    }
    if n == 0 { "empty" } else { s }
}
println(branches(4), "/", branches(0));
// Reading a length and discarding both arms must keep growth linear.
let start = heap_used();
let result = branches(2000);
println(result.length, " ", heap_used() - start < 32768)
