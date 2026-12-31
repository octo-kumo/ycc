import lexer from "../lexer.y";
import parser from "../parser.y";
import ren from "../rename.y";
import tags from "../tags.y";

// Parsing leaves omitted parameters for inference after name resolution.
def first_func(src: str) -> Func {
    let a = ren.rename_program(parser.parse_program(lexer.tokenize(src)));
    assert a.stmts[0].k == K.decl
    let f = (a.stmts[0] as Decl).v as Func
    assert len(f.ptypes) == 1
    f
}

test body_hint {
    assert first_func("def f(a) -> long { a + 1 };").ptypes[0].k == K.tlong
}

test call_site_hint {
    assert first_func("def f(a) -> long { a }; print(f(2));").ptypes[0].k == K.tlong
}

test explicit_annotation {
    assert first_func("def f(a: byte) -> long { a };").ptypes[0].k == K.tbyte
}

test contextual_arrow {
    // Body hints must not type an arrow before call-context checking.
    let f = first_func("let f = x => x + 1;")
    assert f.arrow
    assert f.ptypes[0].k == K.tnone
}
