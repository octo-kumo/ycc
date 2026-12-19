import lexer from "../../../src/y/lexer.y";
print("lexer imported");
let toks = lexer.tokenize("let x = 5;");
print("tokens = " + len(toks) as str);
