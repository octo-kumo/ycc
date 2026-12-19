import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";

let src = "def add(a: long, b: long) { a + b };";
print("tokenizing...");
let toks = lexer.tokenize(src);
print("tokens = " + len(toks) as str);
print("parsing...");
let ast = parser.parse_program(toks);
print("parsed, kind = " + ast.k);
