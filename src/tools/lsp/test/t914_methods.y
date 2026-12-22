import fmt from "../../../y/lsp/fmt.y";
import diag from "../../../y/lsp/diag.y";
import sym from "../../../y/lsp/sym.y";
import pos from "../../../y/lsp/pos.y";

let source = "type Box={value:long};\n"
    + "def(box:Box)add(n:long)->long{box.value+n};\n"
    + "let b:Box={value:3};\nprint(b.add(4));\n";
let formatted = fmt.fmt(source)!;
println("receiver: ", formatted.contains("def (box: Box) add(n: long)"));
println("stable: ", fmt.fmt(formatted)! == formatted);
println("accepted: ", len(diag.diagnose(formatted, ".", "methods.y", "", 0)) == 0);
let outline = sym.symbols(pos.doc_of(formatted));
println("method: ", outline.some((item) => item.name == "add" && item.kind == 6));
