import fmt from "../../../y/lsp/fmt.y";
import scope from "../../../y/lsp/scope.y";

let formatted = fmt.fmt("import{gcd as common,isqrt}from std.math;\nimport std.json as J;\n")!;
println("selection: ", formatted.contains("import { gcd as common, isqrt } from std.math;"));
println("stable: ", fmt.fmt(formatted)! == formatted);
let idx = scope.index_src(formatted, "example.y");
foreach (d in idx.decls) { println(d.name, " from ", idx.imports[d.name]!.name); };
