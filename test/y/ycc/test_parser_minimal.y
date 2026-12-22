import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";

let src = "let x = 5;";
println("tokenizing...");
let toks = lexer.tokenize(src);
println("tokens = " + len(toks) as str);
println("parsing...");
let ast = parser.parse_program(toks);
println("parsed, kind = " + ast.k);
println("stmts = " + len(ast.stmts) as str);
