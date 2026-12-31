// target.y first: native.y flattens arch_x64.y and asm.y, and both call
// target_is_windows(), so the binding must be declared before the readers.
import wintgt from "../target.y";
import lexer from "../lexer.y";
import parser from "../parser.y";
import nemit from "../native.y";
test emit_binding {
    let src = "let x = 5;"
    let toks = lexer.tokenize(src)
    assert len(toks) == 6
    let ast = parser.parse_program(toks)
    assert ast.k == K.block
    assert len(ast.stmts) == 1
    let origin: Origin = { files: [""], nuser: 1, file: [], line: [], mods: [""], scope: import_empty() }
    let r = nemit.emit_program(ast, { src, imports: [], origin, std: [], pkgs: [], ogen: [] },
        false, 0, [], [], false, false, none)
    assert r.ok
    assert len(r.asm) > 0
}
