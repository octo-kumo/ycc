// target.y first: native.y flattens arch_x64.y and asm.y, and both call
// target_is_windows(), so the binding must be declared before the readers.
import wintgt from "../../../src/y/target.y";
import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";
import nemit from "../../../src/y/native.y";
println("all imports loaded");
let toks = lexer.tokenize("let x = 5;");
println("tokens = " + len(toks) as str);
let ast = parser.parse_program(toks);
println("parsed kind = " + ast.k);
let r = nemit.emit_program(ast, { src: "", imports: [], origin: { files: [""], nuser: 1, file: [], line: [], mods: [""], scope: import_empty() }, std: [], pkgs: [], ogen: [] }, false, 0, [], [], false, false, none);
println("asm ok = " + r.ok as str);
println("asm length = " + len(r.asm) as str);
