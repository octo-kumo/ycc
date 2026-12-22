// The formatter may change spacing, not whether a final expression is
// discarded, whether 'else' attaches, or whether '[' starts a statement.
import fmt from "../../../y/lsp/fmt.y";
import diag from "../../../y/lsp/diag.y";

let source = "def keep(flag:bool)->long{\nif(flag){42} // branch\nelse{7}\n}\n"
    + "def split(flag:bool)->[long]{\nif(flag){return [0];};\n[keep(flag)]\n};\n"
    + "def index(flag:bool)->long{\nif(flag){[42]}else{[0]}\n[0]\n}\n"
    + "def discard()->long{42 ;}\n";
let formatted = fmt.fmt(source)!;
println("stable: ", fmt.fmt(formatted)! == formatted);
let sign = fmt.fmt("def neg(x:long)->long{if(x==0){return 0;};-x}")!;
println("separate unary: ", sign.contains("}; -x") && fmt.fmt(sign)! == sign);
let ds = diag.diagnose(formatted, ".", "semis.y", "", 0);
println("only discard is void: ", len(ds) == 1 && ds[0].msg.contains("'discard' body: expected long, got void"));
let values = fmt.fmt("def at(json:[long])->long{json [0]}\ndef doc(){json{answer:42}}")!;
println("index and literal: ", values.contains("json [0]") && values.contains("json{ answer: 42 }") && fmt.fmt(values)! == values);
