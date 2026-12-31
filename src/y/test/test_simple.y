import parser from "../parser.y";
let empty = parser.parse_program(lexer.tokenize(""))
assert empty.k == K.block
assert len(empty.stmts) == 0
