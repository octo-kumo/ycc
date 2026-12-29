// Check the compiler's tokens, including decoded vs source bytes of a string.
import lexer from "../../../src/y/lexer.y";

let simple = lexer.tokenize("let x = 5;");
if simple.map(t => t.t) != [K.kw, K.id, K.op, K.num, K.punct, K.eof] ||
    simple.map(t => t.v) != ["let", "x", "=", "5", ";", ""] {
    eprintln("unexpected tokens for a binding: ", simple);
    exit(1);
}

let src = "def add(a: long, b: long) { a + b };\nprint(add(3, 4));\n// comment\nlet x = \"hi\\n\";";
let toks = lexer.tokenize(src);
let want = ["def", "add", "(", "a", ":", "long", ",", "b", ":", "long", ")", "{", "a", "+", "b", "}", ";",
    "print", "(", "add", "(", "3", ",", "4", ")", ")", ";", "let", "x", "=", "hi\n", ";", ""];
if toks.map(t => t.v) != want {
    eprintln("unexpected token stream: ", toks);
    exit(1);
}
let lit = toks[len(toks) - 3];
if lit.t != K.str || lit.line != 4 || lit.col != 9 || src[lit.off:lit.end] != "\"hi\\n\"" {
    eprintln("incorrect source span for escaped string: ", lit);
    exit(1);
}
