// Shape-preserving renames: * visits one child, [] visits an ordered list.
// Ordinary fields are copied. Every visit threads the scope state forward.
#{
    let shapes = [
        "while While cond* body*",
        "for For init* cond* step* body*",
        "sliceassign SliceAssign arr* lo* hi* v*",
        "un Un op e*",
        "addrderef Wrap e*",
        "bin Bin op l* r*",
        "incdec IncDec op pre tgt*",
        "opassign OpAssign op tgt* v*",
        "store Store p* v*",
        "ret Wrap e*",
        "array ArrLit elems[]",
        "arrrep ArrRep v* n",
        "reclit RecLit keys vals[]",
        "maplit RecLit keys vals[]",
        "index Index arr* idx*",
        "slice Slice arr* lo* hi*",
        "idxassign IdxAssign arr* idx* v*",
    ];
    let out = "";
    foreach (shape in shapes) {
        let parts = shape.split(" ");
        let name = parts[0];
        let typ = parts[1];
        out += "def rn_" + name + "(node: " + typ + ", st: RnSt) -> RnRes {\n";
        let fields = "eid: node.eid, k: node.k, line: node.line, col: node.col";
        let state = "st";
        for i in 2..len(parts) {
            let field = parts[i];
            let value = "node." + field;
            let list = field[len(field) - 2:] == "[]";
            let child = field[len(field) - 1:] == "*";
            if (list || child) {
                field = field[:len(field) - (list ? 2 : 1)];
                let result = "r" + i as str;
                let visit = list ? "rn_list" : "rn_node";
                out += "let " + result + " = " + visit + "(node." + field + ", " + state + ");\n";
                value = result + (list ? ".nodes" : ".node");
                state = result + ".st";
            };
            fields += ", " + field + ": " + value;
        };
        out += "let result: " + typ + " = {" + fields + "};\n";
        out += "let renamed: Node = result;\n{st: " + state + ", node: renamed}\n};\n";
    };
    // Dispatch only the shapes with binding-sensitive behavior; literals
    // and the remaining leaves pass through unchanged.
    let handlers = [
        "un rn_un Un",
        "addr rn_addrderef Wrap",
        "deref rn_addrderef Wrap",
        "bin rn_bin Bin",
        "call rn_call Call",
        "kw_if rn_if If",
        "kw_while rn_while While",
        "block rn_blocknode Block",
        "decl rn_decl Decl",
        "func rn_func Func",
        "assign rn_assign Assign",
        "incdec rn_incdec IncDec",
        "opassign rn_opassign OpAssign",
        "store rn_store Store",
        "ret rn_ret Wrap",
        "array rn_array ArrLit",
        "setlit rn_array ArrLit",
        "trycatch rn_trycatch TryCatch",
        "arrrep rn_arrrep ArrRep",
        "rec rn_reclit RecLit",
        "map rn_maplit RecLit",
        "index rn_index Index",
        "slice rn_slice Slice",
        "dot rn_dot Dot",
        "idxassign rn_idxassign IdxAssign",
        "dotassign rn_dotassign DotAssign",
        "kw_foreach rn_foreach Foreach",
        "forrange rn_forrange ForRange",
        "kw_for rn_for For",
        "sliceassign rn_sliceassign SliceAssign",
        "rectest rn_typed_e Narrow",
        "narrow rn_typed_e Narrow",
        "cast rn_typed_e Narrow",
        "convert rn_typed_e Narrow",
        "convdef rn_typed_e Narrow",
        "matchend rn_matchend Wrap",
    ];
    out += "def rn_node_go(node: Node, st: RnSt) -> RnRes {\n";
    out += "if (node.k == K.id) { let id: Leaf = node as Leaf; return rn_id(st, id.v, id.line, id.col); };\n";
    foreach (handler in handlers) {
        let parts = handler.split(" ");
        out += "if (node.k == K." + parts[0] + ") { return " + parts[1] + "(node as " + parts[2] + ", st); };\n";
    };
    out + "{st: st, node: node} };\n"
}#
