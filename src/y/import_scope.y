// Import directives are consumed before parsing. Keep their bindings with the
// resolved unit: the driver can resolve several packages before compiling any.
import lexer from "./lexer.y";

type ImportItem = { member: str, local: str, col: long, member_col: long };
type ImportSpec = { name: str, path: str, standard: bool, alias: bool, items: [ImportItem], error: str, col: long };
type ImportBinding = { owner: long, target: long, module: str, member: str, local: str,
    alias: bool, line: long, col: long, member_col: long, file: long, source_line: long };
type ImportIssue = { msg: str, line: long, col: long };
type ImportInfo = { owners: [long], public: [[str]], bindings: [ImportBinding], issues: [ImportIssue], templates: [str] };

def import_empty() -> ImportInfo {
    { owners: [0], public: [[]], bindings: [], issues: [], templates: [] }
};

// A directive owns the whole line, apart from comments.
def import_parse(line: str) -> ImportSpec {
    let ts = lexer.tokenize_lsp(line);
    // The tolerant lexer also serves editors working on incomplete lines.
    let pos = 0;
    foreach (tok in ts) {
        if (tok.t != K.comment && tok.t != K.doc) { ts[pos] = tok; pos++; };
    };
    let p = 1;
    let spec: ImportSpec = { name: "", path: "", standard: false, alias: false, items: [], error: "", col: 1 };
    if (ts[p].v == "{") {
        p++;
        while (true) {
            if (ts[p].t != K.id) { return {...spec, error: "expected an imported name", col: ts[p].col}; };
            let original = ts[p];
            p++;
            if (ts[p].v == "as") {
                p++;
                if (ts[p].t != K.id) { return {...spec, error: "expected an import alias", col: ts[p].col}; };
                p++;
            };
            spec.items += { member: original.v, local: ts[p - 1].v, col: ts[p - 1].col, member_col: original.col };
            if (ts[p].v != ",") { break; };
            p++;
            if (ts[p].v == "}") { break; };
        };
        if (ts[p].v != "}") { return {...spec, error: "expected ',' or '}' in import", col: ts[p].col}; };
        p++;
        if (ts[p].v != "from") { return {...spec, error: "expected 'from' after import list", col: ts[p].col}; };
        p++;
    } else if (ts[p].t == K.id && ts[p + 1].v == "from") {
        spec.items += { member: "", local: ts[p].v, col: ts[p].col, member_col: ts[p].col };
        p += 2;
        if (ts[p].t != K.str) { return {...spec, error: "expected a quoted import path", col: ts[p].col}; };
    };
    if (len(spec.items) > 0 && ts[p].t == K.str) {
        spec.path = ts[p].v;
        if (spec.path == "") { return {...spec, error: "expected a nonempty import path", col: ts[p].col}; };
        spec.name = spec.items[0].local;
        p++;
    } else {
        if (ts[p].v == "std" && ts[p + 1].v == ".") { spec.standard = true; p += 2; };
        if (ts[p].t != K.id) { return {...spec, error: "expected a module name", col: ts[p].col}; };
        spec.name = ts[p].v;
        p++;
        if (len(spec.items) == 0) {
            if (ts[p].v == "as") {
                spec.alias = true;
                p++;
                if (ts[p].t != K.id) { return {...spec, error: "expected a module alias", col: ts[p].col}; };
                p++;
            };
            spec.items += { member: "", local: ts[p - 1].v, col: ts[p - 1].col, member_col: ts[p - 1].col };
        };
    };
    if (ts[p].t != K.eof && ts[p].v != ";") { return {...spec, error: "unexpected token in import", col: ts[p].col}; };
    if (ts[p].v == ";" && p + 1 < pos && ts[p + 1].t != K.eof) {
        return {...spec, error: "unexpected code after import", col: ts[p + 1].col};
    };
    spec
};

let import_info = import_empty();
let import_lines: [long] = [];
let import_mods: [str] = [];
let import_scopes: [[ImportBinding]] = [];
let import_restricted: [str] = [];
let import_advanced = false;
let import_used_lines: [long] = [];

let import_paths: [str] = [];
let import_numbers: [long] = [];

def import_location(line: long) -> str {
    // A single unspliced unit has a path but no line mapping.
    if line > 0 && !len(import_numbers) && len(import_paths) == 1 && import_paths[0] != "" {
        return import_paths[0] + ":" + line as str
    }
    if (line < 1 || line > len(import_numbers)) { return "line " + line as str; };
    let fid = import_lines[line - 1];
    let num = import_numbers[line - 1];
    if (fid < len(import_paths) && import_paths[fid] != "") { return import_paths[fid] + ":" + num as str; };
    "line " + num as str
};

def import_begin(info: ImportInfo, files: [long], mods: [str], paths: [str], numbers: [long]) -> void {
    import_paths = paths;
    import_numbers = numbers;
    import_info = info;
    import_lines = files;
    import_mods = mods;
    import_scopes = [];
    import_restricted = [];
    import_advanced = false;
    import_used_lines = [];
    for i in 0..len(info.owners) { import_scopes += [[]]; };
    foreach (b in info.bindings) {
        import_scopes[b.owner] += b;
        if (b.member != "" || b.alias || (b.module != "" && b.module != b.local)) {
            import_advanced = true;
            if (b.module != "" && !(b.module in import_restricted)) { import_restricted += b.module; };
        };
    };
};

// Legacy path directives disappear completely from the spliced source.
// Their diagnostic sites follow the source and its EOF line, indexed by
// binding ordinal. Never add these positions to the editor's line map.
def import_site(info: ImportInfo, n: long, line: long) -> ImportBinding? {
    let i = line - n - 2;
    if (i >= 0 && i < len(info.bindings) && info.bindings[i].line == line) {
        return some(info.bindings[i]);
    };
    none
};

def import_file(line: long) -> long {
    if (line > 0 && line <= len(import_lines)) { return import_info.owners[import_lines[line - 1]]; };
    if (line > len(import_lines) + 1) {
        let site = import_site(import_info, len(import_lines), line);
        if (site != none) { return site!.owner; };
    };
    0
};

def import_module(line: long) -> str {
    let fid = import_file(line);
    if (fid < len(import_mods)) { import_mods[fid] } else { "" }
};

// Direct edges, not the transitive link set. A selection opts in to only
// that spelling at the declaration site, even when it binds a local alias.
def import_line(line: long, module: str, member: str, decl_line: long) -> long {
    let owner = import_file(line);
    if (owner >= len(import_scopes)) { return 0; };
    foreach (b in import_scopes[owner]) {
        if (b.member != "" && b.member != member) { continue; };
        if (decl_line > 0 && b.target >= 0) {
            if (b.target == import_file(decl_line)) { return b.line; };
        } else if (b.module == module && module != "") { return b.line; };
    };
    0
};

def private_member(owner: long, name: str, line: long) -> str {
    if (owner < 0 || owner >= len(import_info.public) || owner == import_file(line)) { return ""; };
    let public = import_info.public[owner];
    if (len(public) == 0) { return ""; };
    let key = name;
    if (owner < len(import_mods) && import_mods[owner] != "" && key.starts_with(import_mods[owner] + ".")) {
        key = key[len(import_mods[owner]) + 1:];
    };
    // A case has the visibility of its enclosing enum.
    let dot = index_of(key, ".");
    if (dot > 0) { key = key[:dot]; };
    let cut = index_of(key, "$");
    if (cut >= 0) { key = key[:cut]; };
    if (key in public) { return ""; };
    "module does not export '" + key + "'"
};

def import_direct(line: long, module: str, member: str, decl_line: long = 0) -> bool {
    (decl_line <= 0 || private_member(import_file(decl_line), member, line) == "") && import_line(line, module, member, decl_line) > 0
};

def import_use(line: long, module: str, member: str, decl_line: long = 0) -> void {
    let at = import_line(line, module, member, decl_line);
    if (at > 0 && !(at in import_used_lines)) { import_used_lines += at; };
};

def import_qualified(module: str, member: str) -> str {
    if (module == "") { member } else { module + "." + member }
};

// The empty string means no binding. Keep that distinct from an identity
// mapping: a same-named selection from a legacy flat file is still a binding.
def import_binding(line: long, name: str) -> str {
    if (!import_advanced) { return ""; };
    let dot = index_of(name, ".");
    let prefix = if (dot < 0) { name } else { name[:dot] };
    foreach (b in import_scopes[import_file(line)]) {
        if (b.local != prefix) { continue; };
        if (dot < 0) {
            if (b.member != "") { return import_qualified(b.module, b.member); };
        } else if (b.member == "") {
            return import_qualified(b.module, name[dot + 1:]);
        } else {
            return import_qualified(b.module, b.member + name[dot:]);
        };
    };
    ""
};

def import_target(line: long, name: str) -> str {
    let target = import_binding(line, name);
    if (target == "") { name } else { target }
};

// Canonical package and module names exist in the flat compiler tables even
// when a file imported only a selection. They are not extra source bindings.
def import_hidden(line: long, name: str) -> bool {
    if (!(name in import_restricted) || import_module(line) == name) { return false; };
    foreach (b in import_scopes[import_file(line)]) {
        if (b.member == "" && b.local == name) { return false; };
    };
    true
};
