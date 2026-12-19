import lexer from "../../../src/y/lexer.y";
let src = "let x = \"hi\\n\";";
print("calling tokenize...");
let toks = lexer.tokenize(src);
print("done, count = " + len(toks) as str);
let i = 0;
while (i < len(toks)) {
    print(i as str + ": " + toks[i].t + " = " + toks[i].v);
    i = i + 1;
};
