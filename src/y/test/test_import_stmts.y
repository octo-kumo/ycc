import lexer from "../lexer.y";
let toks = lexer.tokenize("let x = 5;")
assert len(toks) == 6
assert toks[5].t == K.eof
assert toks[5].off == 10
