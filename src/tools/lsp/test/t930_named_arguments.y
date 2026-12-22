import fmt from "../../../y/lsp/fmt.y";
import diag from "../../../y/lsp/diag.y";

let src = "def index(start:long,extra=0)->long{start+extra};\n"
    + "let xs=[1,2,3,4];\nlet part=xs[index(extra:1,start:0):3];\nprint(part);\n";
let formatted = fmt.fmt(src)!;
println("labels and slice: ", formatted.contains("index(extra: 1, start: 0):3"));
println("stable: ", fmt.fmt(formatted)! == formatted);
let ds = diag.diagnose(formatted, ".", "named.y", "", 0);
println("accepted: ", len(ds) == 0);
