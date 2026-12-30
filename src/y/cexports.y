// Only the root unit can publish native symbols. This is separate from
// Y's module visibility; 'export' never changes an image's dynamic table.
import foreign from "./foreign.y";
import cabi from "./cabi.y";
import types from "./types.y";

def collect_exports(stmts: [Node], files: [long]) -> { str => str } {
    let names: { str => str } = {};
    for stmt in stmts {
        if stmt.k != K.decl { continue }
        let decl = stmt as Decl;
        if decl.kind != "def" || decl.v.k != K.func { continue }
        let fn = decl.v as Func;
        if fn.label.starts_with("cabi:") {
            // Path imports are spliced before parsing. Their public C
            // surface must not become part of a different image by accident.
            if !len(files) || (decl.line > 0 && decl.line <= len(files) && files[decl.line - 1] == 0) {
                names[decl.name] = fn.label[5:]
            }
            // From here on this is a normal Y body, not a native decl.
            fn.label = ""
        }
    }
    names
}

def check_exports(stmts: [Node], names: { str => str }, raw: bool, errors: [Diag]) -> void {
    let seen: { str => bool } = {};
    for stmt in stmts {
        if stmt.k != K.decl { continue }
        let decl = stmt as Decl;
        if decl.kind != "def" || decl.v.k != K.func || !(decl.name in names) { continue }
        let name = names[decl.name]!;
        let fn = decl.v as Func;
        let reason = "";
        if !raw { reason = "cabi is forbidden by --no-raw" }
        else if !cabi.c_name(name) || name.starts_with("y_") ||
        name in ["_start", "dlopen", "dlclose", "dlsym", "dlerror"] {
            reason = "invalid or reserved C symbol '" + name + "'"
        } else if name in seen {
            reason = "duplicate cabi symbol '" + name + "'"
        } else if cabi.c_signature(fn.ptypes, fn.ret) == "" {
            reason = "invalid cabi signature for '" + name + "': use fixed-width numbers, bool, raw pointers, packed records or a void result"
        }
        if reason != "" { errors += err_at(reason, decl.line, decl.col, "Y105") }
        seen[name] = true;
        if foreign.shared { foreign.reserve(name) }
    }
    if foreign.shared && !len(names) && !len(errors) {
        errors += err_at("--shared requires at least one cabi def", 1, 1, "Y105")
    }
}

// These are ordinary C structs, NOT #pragma pack(1). The bridges marshal
// fields individually between the Y packed layout and the platform layout.
def c_type(t: Type) -> str {
    if t.k == K.tvoid { return "void" }
    if t.k == K.tptr {
        let to = (t as TPtr).to;
        if to.k in [K.tref, K.tpack] { return "void *" }
        return self(to) + " *"
    }
    if t.k == K.tpack {
        let fields = "";
        let used: { str => bool } = {};
        for i, field in (t as TPack).fields {
            let typ = field.typ;
            let suffix = "";
            if typ.k == K.tarrfix {
                let arr = typ as TFix;
                suffix = "[" + arr.n as str + "]";
                typ = arr.of
            }
            let id = cabi.c_name(field.name) ? field.name : "field_" + i as str;
            while id in used { id += "_" }
            used[id] = true;
            fields += "    " + self(typ) + " " + id + suffix + ";\n"
        }
        let name = types.type_identity(t);
        name = name[last_index_of(name, ".") + 1:];
        // A preceding parameter (e.g. arg0) can hide a typedef in C.
        // A member can do the same in C++. Tags remain unambiguous.
        return "struct " + foreign.add_record(":" + name + ":" + fields, cabi.c_name(name) ? name : "", fields)
    }
    match cabi.c_scalar(t) {
        "b" => "bool", "f" => "float", "d" => "double",
        "c" => "int8_t", "C" => "uint8_t", "s" => "int16_t", "S" => "uint16_t",
        "i" => "int32_t", "I" => "uint32_t", "l" => "int64_t", _ => "uint64_t"
    }
}

def publish(name: str, label: str, fn: Func) -> void {
    let args: [str] = [];
    for i, t in fn.ptypes { args += c_type(t) + " arg" + i as str }
    let prototype = c_type(fn.ret) + " " + name + "(" + (len(args) == 0 ? "void" : join(args, ", ")) + ");\n";
    foreign.add_entry(name, label, cabi.c_signature(fn.ptypes, fn.ret), prototype)
}

export { collect_exports, check_exports, publish };
