// String methods: `s.m(args)` on any str value (types.y str_method).
let s = "  Hello, World  ";
println("[" + s.trim() + "]");
println("[" + s.strip() + "]");
println("[" + s.trim_start() + "]");
println("[" + s.lstrip() + "]");
println("[" + s.trim_end() + "]");
println("[" + s.rstrip() + "]");
println("str 1 2 3".split(" "));
println("a,b,,c".split(","));
println(", ".join(["x", "y", "z"]));
println("-".join([1, 2, 3]));
println("7".pad_left(3, "0"));
println("[" + "ab".pad_left(5) + "]");
println("[" + "ab".pad_right(5) + "]");
println("ab".pad_right(7, "-="));
println("abc".pad_left(2));
println("[" + "ab".center(7, "*") + "]");
println("[" + "ab".center(6) + "]");
println("hello".starts_with("he"), " ", "hello".starts_with("lo"), " ", "hello".starts_with(""));
println("hello".ends_with("lo"), " ", "hello".ends_with("he"), " ", "lo".ends_with("hello"));
println("hello".contains("ell"), " ", "hello".contains("xyz"), " ", "hello".contains(""));
println("hello".index_of("l"), " ", "hello".last_index_of("l"), " ", "hello".index_of("z"));
println("banana".count("an"), " ", "aaaa".count("aa"), " ", "abc".count(""));
println("a-b-c".replace("-", "+"), " ", "aaa".replace("a", "bb"), " ", "abc".replace("", "x"), " ", "abc".replace("z", "y"));
println("Hello, World 123".upper(), " ", "Hello, World 123".lower());
println("ab".repeat(3), "|", "x".repeat(0), "|", "y".repeat(0 - 2), "|");
println("one\ntwo\r\nthree\n".lines());
println(len("".lines()), " ", len("\n".lines()), " ", len("a\n\nb".lines()), " ", len("a\nb".lines()));
println(("42" to long)! + 1, " ", "A".ord(), " ", "AB".byte_at(1));
println(len("hi".bytes()));
// chains, and methods on any str-valued expression
println("  a,b ,c  ".trim().split(",")[1].trim().upper());
let words = ["alpha", "beta"];
println(words[0].upper() + words[1].pad_left(6, "."));
def shout(x: str) -> str { x.upper() + "!" };
println(shout("hey").repeat(2));
println("a b c".split(" ").length);
foreach (w in "x=1;y=22".split(";")) {
    let kv = w.split("=");
    println(kv[0].upper() + ": " + kv[1].pad_left(3, "0"));
};
// method names are not reserved: a def, a local and a record field may
// use them, and a field holding a function is still a plain call
def upper(n: long) -> long { n + 1 };
let count = 3;
println(upper(count), " ", "abcabc".count("bc"));
let obj = { upper: def(x: long) -> long { x * 2 } };
println(obj.upper(21));
