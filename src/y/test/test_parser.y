import lexer from "../lexer.y";
import parser from "../parser.y";

def parse_one(text: str) -> Decl {
    let tree = parser.parse_program(lexer.tokenize(text));
    assert tree.k == K.block
    assert len(tree.stmts) == 1
    assert tree.stmts[0].k == K.decl
    tree.stmts[0] as Decl
}

test binding {
    let binding = parse_one("let x = 5;")
    assert binding.name == "x"
    assert binding.v.k == K.num
    assert (binding.v as Leaf).v == "5"
}

test no_parameters {
    let zero = parse_one("def f() { 1 };")
    assert zero.name == "f"
    assert len((zero.v as Func).params) == 0
}

test calls {
    let src = "def add(a: long, b: long) { a + b }; print(add(3, 4 * 2));"
    let tree = parser.parse_program(lexer.tokenize(src))
    assert len(tree.stmts) == 2
    test declaration {
        let decl = tree.stmts[0] as Decl
        let fn = decl.v as Func
        assert decl.name == "add"
        assert fn.params == ["a", "b"]
        let body = fn.body as Block
        assert len(body.stmts) == 1
        let sum = body.stmts[0] as Bin
        assert sum.op == "+"
        assert (sum.l as Leaf).v == "a"
        assert (sum.r as Leaf).v == "b"
    }
    test arguments {
        let outer = tree.stmts[1] as Call
        assert (outer.callee as Leaf).v == "print"
        assert len(outer.args) == 1
        let inner = outer.args[0] as Call
        assert (inner.callee as Leaf).v == "add"
        assert len(inner.args) == 2
        assert (inner.args[0] as Leaf).v == "3"
        let product = inner.args[1] as Bin
        assert product.op == "*"
        assert (product.l as Leaf).v == "4"
        assert (product.r as Leaf).v == "2"
    }
}
