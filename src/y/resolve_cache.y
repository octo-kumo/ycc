// Cache only file-driven resolutions. A generator can observe arbitrary state
// (including its own side effects), not just the files read by the resolver.
import pkg from "./pkg.y";

let recording_inputs = false;
let resolution_inputs: {str => str} = {};

def input_digest(text: str?) -> str {
    if text == none { return "" }
    let h = pkg.pk_hash_new();
    pkg.pk_hash_str(h, text!);
    pkg.pk_hash_text(h)
};

def resolution_read(path: str) -> str? {
    // The reader's growing byte buffer dies as soon as we copy the text.
    let text: str? = none;
    region {
        match fs.read(path) {
            { value: data } => { heap { text = some(from_bytes(data)); } },
            { error: _ } => {}
        }
    }
    if recording_inputs {
        // Keep the exact spelling: a failed lookup can become a shadowing
        // module or overlay. Never publish a mixed snapshot of a changing file.
        let digest = input_digest(text);
        if let some(old) = resolution_inputs[path] {
            if old != digest { recording_inputs = false }
        } else { resolution_inputs[path] = digest }
    }
    text
};

def resolution_body(nr: Resolved, key: str) -> str {
    let out: [str] = [key];
    pack_put(out, len(resolution_inputs) as str);
    for path, digest in resolution_inputs {
        pack_put(out, path);
        pack_put(out, digest);
    }
    pack_put(out, nr.src);
    pack_strs(out, nr.imports);
    pack_strs(out, nr.std);
    pack_strs(out, nr.pkgs);
    let o = nr.origin;
    pack_strs(out, o.files);
    pack_strs(out, o.mods);
    pack_strss(out, o.scope.public);
    pack_strs(out, o.scope.templates);
    for owner in o.scope.owners { pack_put(out, owner as str) }
    pack_put(out, len(o.scope.bindings) as str);
    for b in o.scope.bindings {
        pack_put(out, b.owner as str);
        pack_put(out, b.target as str);
        pack_put(out, b.module);
        pack_put(out, b.member);
        pack_put(out, b.local);
        pack_put(out, b.alias ? "1" : "0");
        pack_put(out, b.line as str);
        pack_put(out, b.col as str);
        pack_put(out, b.member_col as str);
        pack_put(out, b.file as str);
        pack_put(out, b.source_line as str);
    }
    pack_diags(out, res_unused);
    // One run per contiguous range rather than two fields per source line.
    let i = 0;
    while i < len(o.file) {
        let start = i;
        i++;
        while i < len(o.file) && o.file[i] == o.file[start] && o.line[i] == o.line[i - 1] + 1 { i++ }
        pack_put(out, o.file[start] as str);
        pack_put(out, o.line[start] as str);
        pack_put(out, (i - start) as str);
    }
    let body = join(out, "");
    input_digest(some(body)) + "\n" + body
};

def resolution_load(path: str, key: str) -> Resolved? {
    let text = match fs.read_text(path) { { value: v } => v, { error: _ } => "" };
    let at = index_of(text, "\n");
    if at < 1 || at > 21 { return none }
    let body = text[at + 1:];
    if !body.starts_with(key) || text[:at] != input_digest(some(body)) { return none }
    let cur = { s: body, p: len(key) };
    for i in 0..pack_num(cur) {
        let file = pack_get(cur);
        let digest = pack_get(cur);
        if input_digest(resolution_read(file)) != digest { return none }
    }
    let src = pack_get(cur);
    let imports = pack_get_strs(cur);
    let std = pack_get_strs(cur);
    let pkgs = pack_get_strs(cur);
    let files = pack_get_strs(cur);
    let mods = pack_get_strs(cur);
    let scope = import_empty();
    scope.public = pack_get_strss(cur);
    scope.templates = pack_get_strs(cur);
    scope.owners = [];
    for i in 0..len(files) { scope.owners += pack_num(cur) }
    for i in 0..pack_num(cur) {
        let owner = pack_num(cur);
        let target = pack_num(cur);
        let module = pack_get(cur);
        let member = pack_get(cur);
        let local = pack_get(cur);
        let alias = pack_num(cur) != 0;
        let line = pack_num(cur);
        let col = pack_num(cur);
        let member_col = pack_num(cur);
        let file = pack_num(cur);
        scope.bindings += { owner, target, module, member, local, alias, line, col, member_col, file, source_line: pack_num(cur) };
    }
    let unused = pack_get_diags(cur);
    let origin: Origin = { files, nuser: len(files), file: [], line: [], mods, scope };
    while cur.p < len(body) {
        let file = pack_num(cur);
        let line = pack_num(cur);
        let count = pack_num(cur);
        if count <= 0 || count > len(src) + 1 - len(origin.file) { return none }
        for i in 0..count {
            origin.file += file;
            origin.line += line + i;
        }
    }
    res_unused = unused;
    some({ src, imports, origin, std, pkgs, ogen: [] })
};

def resolve_cached(src: str, base: str, root: str, pkgs: [str], roots: [str], slot: str, cid: str, plan: bool, name: str) -> Resolved {
    if slot == "" { return native_resolve_pk(src, base, root, pkgs, roots) }
    let fields: [str] = [];
    pack_strs(fields, [cid, res_target, res_arch, self_dir(), base, root, input_digest(some(src))]);
    pack_strs(fields, pkgs);
    pack_strs(fields, roots);
    let key = "ycc-resolution 1\n" + join(fields, "");
    let path = slot + ".yr";
    if let some(nr) = resolution_load(path, key) {
        if plan { eprint("plan " + name + " resolve hit\n") }
        return nr;
    }
    recording_inputs = true;
    let nr = native_resolve_pk(src, base, root, pkgs, roots);
    if plan { eprint("plan " + name + (meta.mg_n > 0 ? " resolve dynamic (meta)\n" : " resolve miss\n")) }
    if recording_inputs && meta.mg_n == 0 && len(nr.origin.scope.issues) == 0 {
        pkg.pk_publish(path, resolution_body(nr, key));
    }
    recording_inputs = false;
    resolution_inputs = {};
    nr
};
