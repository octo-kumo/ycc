import lexer from "../../../src/y/lexer.y";
println("import loaded");
let toks = lexer.tokenize("let x = 5;");
println("tokens = " + len(toks) as str);
