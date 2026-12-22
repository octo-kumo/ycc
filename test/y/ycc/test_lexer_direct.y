import lexer from "../../../src/y/lexer.y";
let src = "let x = \"hi\\n\";";
println("calling tokenize...");
let toks = lexer.tokenize(src);
println("done, count = " + len(toks) as str);
let i = 0;
while (i < len(toks)) {
    println(i as str + ": " + toks[i].t + " = " + toks[i].v);
    i = i + 1;
};
