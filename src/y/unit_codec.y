// Unit fields in wire order: name:type | writer | reader | empty value.
// Empty writers are derived fields. The interface also includes the effects
// checked by importers, including the initializer bits carried in fx.
#{
    let fields = [
        "name:str||name|name",
        "files:[str]|pack_strs(out, u.files)|pack_get_strs(cur)|[]",
        "exports:[Sym]|pack_exports(out, u.exports)|pack_get_exports(cur, bound)|[]",
        "dfl:[DflCode]|pack_defaults(out, u.dfl)|pack_get_defaults(cur)|[]",
        "init:str|pack_put(out, u.init)|pack_get(cur)|\"\"",
        "bodies:[[long]]||[]|[]",
        "blob:[str]|pack_strs(out, pack_bodies(u))|pack_get_strs(cur)|[]",
        "btext:[[str]]|pack_strss(out, u.btext)|pack_get_strss(cur)|[]",
        "labels:[str]|pack_strs(out, u.labels)|pack_get_strs(cur)|[]",
        "refs:[[str]]||blob.map((b) => blob_refs(b))|[]",
        "rodata:[[str]]|pack_strss(out, u.rodata)|pack_get_strss(cur)|[]",
        "globals:[str]|pack_strs(out, u.globals)|pack_get_strs(cur)|[]",
        "tys:[str]|pack_strs(out, u.tys)|pack_get_strs(cur)|[]",
        "fx:[str]|pack_strs(out, u.fx)|pack_get_strs(cur)|[]",
        "readers:str|pack_put(out, u.readers)|pack_get(cur)|\"\"",
        "pending:PendingBody?||none|none",
        "iface:str||\"\"|\"\"",
    ];
    let iface_fields = ["exports", "dfl", "fx", "tys", "readers"];
    let decl = "";
    let values = "";
    let empty = "";
    let read = "def unit_read(cur: Cursor, name: str, bound: bool) -> Unit {\n";
    let write = "def pack_unit_fields(u: Unit) -> str { let out: [str] = [];\n";
    let check = "def check_unit_fields(cur: Cursor, end: long) -> bool {\n";
    let iface = "def pack_iface(out: [str], u: Unit) -> [str] {\n";
    let summary = "def read_iface(cur: Cursor, u: Unit, bound: bool) -> void {\n";
    let valid = "def check_iface(cur: Cursor, end: long) -> bool {\n";
    let link = "def read_link(cur: Cursor, u: Unit, end: long) -> bool {\n";
    for row in fields {
        let parts = row.split("|");
        let field = parts[0].split(":");
        let name = field[0];
        let typ = field[1];
        if decl != "" { decl += ", "; values += ", "; empty += ", " }
        decl += name + ": " + typ;
        values += name + ": " + name;
        empty += name + ": " + parts[3];
        if name != "name" { read += "let " + name + ": " + typ + " = " + parts[2] + ";\n" }
        let put = parts[1];
        if put == "" { continue }
        write += "out = " + put + ";\n";
        let verify = if put.starts_with("pack_exports(") { "obj_list(cur, end, 3)" }
            else if put.starts_with("pack_defaults(") { "obj_lists(cur, end, true)" }
            else if put.starts_with("pack_strss(") { "obj_lists(cur, end, false)" }
            else if put.starts_with("pack_strs(") { "obj_list(cur, end, 1)" }
            else { "obj_fields(cur, end, 1)" };
        let skip = "if (!" + verify + ") { return false; };\n";
        let assign = "u." + name + " = " + parts[2] + ";\n";
        check += skip;
        if name in iface_fields {
            iface += "out = " + put + ";\n";
            summary += assign;
            valid += skip
        }
        // Do not decode a second copy of declaration identities at link time.
        link += name in iface_fields || name == "init" ? skip : assign
    }
    "type Unit = {" + decl + "};\n" +
        "def unit_empty(name: str) -> Unit { {" + empty + "} };\n" +
        read + "{" + values + "} };\n" + write + "join(out, \"\") };\n" +
        iface + "out };\n" + check + "true };\n" + summary + "};\n" +
        valid + "cur.p == end };\n" + link + "u.refs = u.blob.map(b => blob_refs(b)); cur.p == end };\n"
}#
