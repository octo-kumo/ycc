// t039_fmt_spacing -- type arguments stay tight, an operator's definition reads
// like its use, and a block that starts with a parenthesis keeps its space.
import fmt from "../../../y/lsp/fmt.y";

const LINES = [
    "type Box<T> = { v: T };",
    "type Pair<A, B = long> = { a: A, b: Box<Box<B>> };",
    "def keep<T: long | str>(x: T, y: Box<T>) -> Box<T> { y }",
    "let a = keep<long>(1, b);",
    "let c = a < b && c > (d);",
    "def (a: Vec) * (b: Vec) -> long { (a.x) * b.x }",
    "def -(a: Vec) -> Vec { a }",
    "match v { (a, b) if a < b => 1, A | B => 2 }",
    "let some(x) = o else { return };",
    "let keys = set{ 1, 2 };",
    "let keys: { str } = set{};",
    "if set { use() }",
    "for i, x in xs { }",
    "fail -1",
    "fail - 1",
    "fail(2)",
    "fail -= 1",
    "fail [3, 4]",
    "fail[1]",
    "fail !false",
    "fail!",
    "fail ~0",
    "assert !false",
    "assert -1 < 0",
    "assert [1].length == 1",
    "assert (a || b) && c",
    "assert(1)",
];
for line in LINES {
    let tidy = fmt.fmt(line) ?? "refused\n";
    println(tidy == line + "\n" ? "kept" : "changed: " + tidy, " ", line)
}
print(fmt.fmt("if a<b{(c)}\nlet d=a*b+c<<2;\n") ?? "refused\n");
