// Form constants and table initialization generated together.
#{
    import forms from "./ir_schema.y";
    let out = "";
    let entries = "";
    let widths = "def ir_kind_words(k: long) -> long {\n";
    for id in 0..len(forms.IR_OPERANDS) {
        let op = forms.IR_OPERANDS[id];
        out += "const O_" + op.name + " = " + (id + 1) as str + ";\n";
        widths += "if (k == O_" + op.name + ") { return " + len(op.wire) as str + "; };\n";
    };
    for id in 0..len(forms.IR_FORMS) {
        let row = forms.IR_FORMS[id];
        let spec = row.split("|");
        let parts = spec[0].split(" ");
        let access = spec[1].split(",");
        if len(spec) != 4 || (len(parts) > 2 && len(access) != len(parts) - 2) {
            eprint("bad IR effects: " + row); exit(1)
        }
        let offsets = "";
        let modes = "";
        out += "const F_" + parts[0] + " = " + id as str + ";\n";
        let kinds = "";
        let wire = "";
        for i in 2..len(parts) {
            if kinds != "" { kinds += ", "; offsets += ", "; modes += ", " }
            offsets += (1 + len(wire)) as str;
            modes += "\"" + access[i - 2] + "\"";
            kinds += "O_" + parts[i];
            let found = false;
            foreach (op in forms.IR_OPERANDS) {
                if (op.name == parts[i]) { wire += op.wire; found = true; };
            };
            if (!found) { eprint("unknown operand kind in IR form: " + row); exit(1); };
        };
        if (len(wire) > 7) { eprint("IR form exceeds seven operand fields: " + row); exit(1); };
        entries += "{id: " + id as str + ", mn: \"" + parts[1] + "\", kinds: [" + kinds +
            "], offsets: [" + offsets + "], access: [" + modes + "], flags: \"" + spec[2] +
            "\", implicit: " + spec[3] + ", wire: \"" + wire + "\"},\n";
    };
    out + widths + "1 };\n" +
        "type IrForm = { id: long, mn: str, kinds: [long], offsets: [long], access: [str], flags: str, implicit: long, wire: str };\nlet ir_tab: [IrForm] = [];\nlet ir_ready = false;\ndef ir_init() -> void { heap { ir_tab = [" + entries + "]; } ir_ready = true; };\n"
}#
