import lexer from "../../../src/y/lexer.y";
let src = "let x = 5;";
println("tokenizing...");
let toks = lexer.tokenize(src);
println("done, count = " + len(toks) as str);
