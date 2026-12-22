import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";

let src = "def add(a: long, b: long) { a + b }; print(add(3, 4 * 2));";
println("tokenizing...");
let toks = lexer.tokenize(src);
println("tokens = " + len(toks) as str);
let i = 0;
while (i < len(toks)) {
    println(i as str + ": " + toks[i].t + " = " + toks[i].v);
    i = i + 1;
};
println("parsing...");
let ast = parser.parse_program(toks);
println("parsed, kind = " + ast.k);
