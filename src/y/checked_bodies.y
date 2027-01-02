// A cold checked body is a preorder tape, not a second tree. Keep types
// (including recursive nominal identities) and strings by reference. Only
// the current body has mutable Node records. Neither the tape nor the
// workspace is part of the object format.

// Generate both directions together. The shape, not the syntax tag, selects
// the record layout. Nested functions have independent identities and stay
// with their enclosing declaration on the eager path.
#{
    import shapes from "./ast_schema.y";
    let save = "";
    let load = "";
    for i, spec in shapes.AST_SHAPES {
        let fields = spec.split(" ");
        let name = fields[0];
        if i { save += ",\n" }
        if name == "Func" { save += "Func _f => { eprintln(\"internal error: nested function in indexed body\"); exit(1) }"; continue }
        let tag = i as str;
        save += name + (len(fields) == 1 ? " _n" : " n") + " => { tape_header(t, node, " + tag + "); ";
        let init = "k: 0, line: 0, col: 0, eid: 0";
        let fill = "n.k = k; n.line = line; n.col = col; n.eid = eid; ";
        for item in fields[1:] {
            let pair = item.split(":");
            let key = pair[0];
            let kind = pair[1];
            let f = "n." + key;
            let zero = "0";
            let value = "tape_word(r)";
            if kind == "Node" {
                save += "save_node(t, " + f + "); ";
                zero = "empty"; value = "read_node(r)"
            } else if kind == "[Node]" {
                save += "t.words += len(" + f + "); for child in " + f + " { save_node(t, child) }; ";
                zero = "[]"; value = "tape_children(r)"
            } else if kind == "long" || kind == "bool" {
                if kind == "bool" { zero = "false"; value += " != 0"; f = "(" + f + " ? 1 : 0)" }
                save += "t.words += " + f + "; "
            } else {
                let col = "text";
                let idx = "text";
                zero = "\"\"";
                if kind == "Type" { col = "types"; idx = "typ"; zero = "{ k: K.tnone }" }
                else if kind == "[str]" { col = "lists"; idx = "list"; zero = "[]" }
                else if kind == "[long]" { col = "orders"; idx = "order"; zero = "[]" }
                else { assert kind == "str" }
                save += "t." + col + " += " + f + "; ";
                value = "r.tape." + col + "[r." + idx + "]; r." + idx + "++"
            }
            init += ", " + key + ": " + zero;
            fill += "n." + key + " = " + value + "; "
        }
        save += "}";
        load += "if shape == " + tag + " { if at == len(pool) { let fresh: " + name + " = {" + init + "}; pool += fresh }; let n = pool[at] as " + name + "; " + fill + "return pool[at] };\n"
    }
    "def save_node(t: BodyTape, node: Node) -> void { match node {" + save + "} };\n" +
    "def read_node(r: BodyReader) -> Node { let head = tape_word(r); let loc = tape_word(r); " +
    "let shape = head & 255; let k = (head >> 8) & 255; let eid = head >> 16; let line = loc >>> 32; let col = loc & 4294967295; " +
    "if head < 0 { shape = loc; k = tape_word(r); eid = tape_word(r); line = tape_word(r); col = tape_word(r) }; " +
    "while len(r.pool) <= shape { r.pool += [[]]; r.used += 0 }; let pool = r.pool[shape]; let at = r.used[shape]; r.used[shape]++; let empty = r.empty; " + load +
    "eprintln(\"internal error: invalid indexed body shape\"); exit(1); empty };"
}#
