// A search is one pass, and a match reports only the groups that took part.
import regex;
def show(p: str, s: str) -> void {
    foreach (m in regex.find(regex.compile(p)!, s)) { print(m.caps, " "); };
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
println(regex.search(regex.compile("a+$")!, a) == none);
println(regex.search(regex.compile("(a+)+$")!, a) == none);
println(regex.search(regex.compile("x(a|b)*y")!, "xab".repeat(n / 10) + "z y"[1:]) == none);
println(regex.start(regex.search(regex.compile("a*b$")!, a)!, 0));
let before = heap_used();
regex.search(regex.compile("(a+)$")!, a);
println(heap_used() - before < 100000);
