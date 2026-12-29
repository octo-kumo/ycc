// Every semantic field participates, including call evaluation order. Generate
// the walk from the same schema that numbers and rewrites the tree.
#{
    import shapes from "./ast_schema.y";
    let arms: [str] = [];
    for shape in shapes.AST_SHAPES {
        let parts = shape.split(" ");
        let code = "";
        for spec in parts[1:] {
            let pair = spec.split(":");
            let key = pair[0];
            let typ = pair[1];
            let val = "n." + key;
            let list = typ.starts_with("[");
            if list {
                code += "pkg.pk_mix(s.h,len(" + val + ")); for v in " + val + " { ";
                val = "v";
                typ = typ[1:len(typ) - 1];
            }
            if typ == "Node" { code += "fn_node_key(s," + val + ");" }
            else if typ == "Type" { code += "fn_type_key(s," + val + ");" }
            else if typ == "str" {
                if parts[0] == "Leaf" { code += "if n.k == K.id { fn_name_key(s,n.v) } else { pkg.pk_hash_str(s.h,n.v) };" }
                else if key in ["name", "other", "params"] { code += "fn_name_key(s," + val + ");" }
                else { code += "pkg.pk_hash_str(s.h," + val + ");" }
            } else if typ == "bool" { code += "pkg.pk_mix(s.h," + val + " ? 1 : 0);" }
            else if typ == "long" {
                if key == "nline" { val = val + " == 0 ? 0 : " + val + " - s.line + 2147483648" }
                if key == "ppos" { val += " - s.line * 65536" }
                if key in ["ppos", "order", "n"] {
                    code += "pkg.pk_mix(s.h,(" + val + ") >>> 32);pkg.pk_mix(s.h,(" + val + ") & 4294967295);"
                } else { code += "pkg.pk_mix(s.h," + val + ");" }
            } else { eprintln("unhandled syntax field: ", spec); exit(1) }
            if list { code += " };" }
        }
        arms += parts[0] + (code == "" ? " _n" : " n") + " => {" + code + "}"
    }
    "def fn_shape(s: FnScan, node: Node) -> void { match node {" + join(arms, ",\n") + "} };"
}#
