import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";
print("imports loaded");
let toks = lexer.tokenize("let x = 5;");
print("tokens = " + len(toks) as str);
let ast = parser.parse_program(toks);
print("parsed kind = " + ast.k);
