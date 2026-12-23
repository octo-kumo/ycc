// A search is one pass, and a match reports only the groups that took part.
import regex;
def must(p: str) -> regex.Re {
    if let { value: r } = regex.compile(p) { return r; };
    println("compile failed");
    exit(1);
    { pattern: "", prog: [], classes: [], nclass: 0, first: -1, literal: "", need: "", anchored: false, groups: 0, names: {} }
};
def show(p: str, s: str) -> void {
    foreach (m in must(p).find(s)) { print(m.caps, " "); };
    println();
};
// Group 1 fails after the pattern has begun it; the other branch matches.
show(".|(\\Bx?\\w|c)b", "baab");
show("x(?:(a)c|ab)", "xq xab xac");
show("(a|b)+c", "ababd abc");
show("a+$", "aa aab aaa");
show("(a+)(b+)?$", "ab aabb aa");
show("\\b\\w+", "  hi there");
let n = 200000;
let a = "a".repeat(n) + "b";
println(must("a+$").search(a) == none);
println(must("(a+)+$").search(a) == none);
println(must("x(a|b)*y").search("xab".repeat(n / 10) + "z y"[1:]) == none);
println(must("a*b$").search(a)!.start);
let before = heap_used();
must("(a+)$").search(a);
println(heap_used() - before < 100000);
