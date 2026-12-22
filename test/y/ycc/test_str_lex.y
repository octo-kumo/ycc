import lexer from "../../../src/y/lexer.y";
let src = "let x = \"hi\\n\";";
println("tokenizing: " + src);
let toks = lexer.tokenize(src);
println("done, count = " + len(toks) as str);
