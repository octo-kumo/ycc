// Exact Node records and child operations, generated from one schema.
// Callers own recursion and scope-sensitive handling of functions/loops.
#{
    import shapes from "./ast_schema.y";
    import codegen from "./shape_codegen.y";
    let schema = codegen.meta_shape_codegen("Node", "node", "k:long line:long col:long eid:long", shapes.AST_SHAPES, [], []);

// Imported defaults (line zero) can survive across compilation passes.
// Never stamp them with an ID belonging to one tree. Repeated occurrences
// of already numbered nodes also need their own record.
    let arms = "";
    let walks = "";
    for shape in shapes.AST_SHAPES {
        let parts = shape.split(" ");
        let walk = "";
        let body = "let shared = orig.eid != 0 || orig.line == 0; let n = orig; if shared { n = { ...orig }; }; ids.next++; n.eid = ids.next; ";
        for item in parts[1:] {
            let pair = item.split(":");
            let f = "n." + pair[0];
            if pair[1] == "Node" { walk += "node_walk(" + f + ", visit); "; body += f + " = number_node(ids, " + f + "); " }
            if pair[1] == "[Node]" {
                walk += "for child in " + f + " { node_walk(child, visit); }; "
                body += "if shared { " + f + " = " + f + "[:]; }; for i in 0..len(" + f + ") { " + f + "[i] = number_node(ids, " + f + "[i]); }; "
            }
        }
        if arms != "" { arms += ",\n"; walks += ",\n" }
        walks += parts[0] + (walk == "" ? " _n" : " n") + " => { " + walk + "}"
        arms += parts[0] + " orig => { " + body + "let result: Node = n; result }"
    }
    // Reuse a single visitor for the whole traversal. Returning false prunes a subtree.
    schema + "def node_walk(node: Node, visit: (Node)->bool) -> void { if visit(node) { match node {" + walks + "} } };\n" +
        "type NodeIds = { next: long }; def number_node(ids: NodeIds, node: Node) -> Node { match node {" + arms + "} };"
}#
