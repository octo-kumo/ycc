// Check the compiler's tokens, including decoded vs source bytes of a string.
import lexer from "../lexer.y";

test binding {
    let simple = lexer.tokenize("let x = 5;")
    assert simple.map(t => t.t) == [K.kw, K.id, K.op, K.num, K.punct, K.eof]
    assert simple.map(t => t.v) == ["let", "x", "=", "5", ";", ""]
}

test multiline {
    let src = "def add(a: long, b: long) { a + b };\nprint(add(3, 4));\n// comment\nlet x = \"hi\\n\";"
    let toks = lexer.tokenize(src)
    test tokens {
        assert toks.map(t => t.v) == ["def", "add", "(", "a", ":", "long", ",", "b", ":", "long", ")", "{", "a", "+", "b", "}", ";",
            "print", "(", "add", "(", "3", ",", "4", ")", ")", ";", "let", "x", "=", "hi\n", ";", ""]
    }
    test escaped_span {
        let lit = toks[len(toks) - 3]
        assert lit.t == K.str
        assert lit.line == 4
        assert lit.col == 9
        assert src[lit.off:lit.end] == "\"hi\\n\""
    }
}
