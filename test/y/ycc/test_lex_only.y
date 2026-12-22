import lexer from "../../../src/y/lexer.y";
let src = "let x = 5;";
let toks = lexer.tokenize(src);
println("tokens = " + len(toks) as str);
let i = 0;
while (i < len(toks)) {
    println(toks[i].t + ":" + toks[i].v);
    i = i + 1;
};
