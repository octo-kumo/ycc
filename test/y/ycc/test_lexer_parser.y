import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";
println("imports loaded");
let toks = lexer.tokenize("let x = 5;");
println("tokens = " + len(toks) as str);
let ast = parser.parse_program(toks);
println("parsed kind = " + ast.k);
