// Parse through the real front end. The unit runner checks the exit status,
// so a wrong tree must fail even when it can still be printed.
import lexer from "../../../src/y/lexer.y";
import parser from "../../../src/y/parser.y";

def parse_one(text: str) -> Decl {
    let tree = parser.parse_program(lexer.tokenize(text));
    if tree.k != K.block || len(tree.stmts) != 1 || tree.stmts[0].k != K.decl {
        eprintln("expected one declaration: ", tree);
        exit(1);
    }
    tree.stmts[0] as Decl
}

let binding = parse_one("let x = 5;");
if binding.name != "x" || binding.v.k != K.num || (binding.v as Leaf).v != "5" { exit(1) }
let zero = parse_one("def f() { 1 };");
if zero.name != "f" || len((zero.v as Func).params) != 0 { exit(1) }

let src = "def add(a: long, b: long) { a + b }; print(add(3, 4 * 2));";
let tree = parser.parse_program(lexer.tokenize(src));
if len(tree.stmts) != 2 { eprintln("unexpected statements: ", tree); exit(1) }
let decl = tree.stmts[0] as Decl;
let fn = decl.v as Func;
if decl.name != "add" || fn.params != ["a", "b"] { eprintln("unexpected declaration: ", decl); exit(1) }
let sum = (fn.body as Block).stmts[0] as Bin;
if sum.op != "+" || (sum.l as Leaf).v != "a" || (sum.r as Leaf).v != "b" { exit(1) }
let outer = tree.stmts[1] as Call;
let inner = outer.args[0] as Call;
if (outer.callee as Leaf).v != "print" || len(outer.args) != 1 ||
    (inner.callee as Leaf).v != "add" || len(inner.args) != 2 { exit(1) }
let product = inner.args[1] as Bin;
if (inner.args[0] as Leaf).v != "3" || product.op != "*" ||
    (product.l as Leaf).v != "4" || (product.r as Leaf).v != "2" { exit(1) }
