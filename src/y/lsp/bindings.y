// A compiler binding is local to one splice. Across compilation units join
// on the declaration's original path and source position, never its $ suffix.
import fs;
import json;
import path;
import hostos from "../host_linux.y";
import serve from "./serve.y";
import workspace from "./workspace.y";
import features from "./features.y";
import nav from "./nav.y";
import scan from "./scan.y";
import pos from "./pos.y";
import rpc from "./rpc.y";

type BindingTarget = { file: str, line: long, col: long, name: str, top: bool, parameter: bool, scope_start: long };

def binding_name(binding: str) -> str {
    if method_key(binding) != "" { return method_key(binding) }
    let base = xref.strip_uniq(binding);
    base[last_index_of(base, ".") + 1:]
}

def binding_at(pr: Prepared, line: long, col: long) -> str {
    for site in pr.sites {
        if site.line == line && site.col == col { return site.binding }
    }
    ""
}

def binding_target(pr: Prepared, binding: str) -> BindingTarget? {
    if binding == "" || !binding.contains("$") { return none }
    for site in pr.sites {
        if !site.declaration || site.binding != binding { continue }
        let loc = origin_position(pr.origin, site.line);
        let text = source_read(loc.file);
        if text == none { return none }
        let name = binding_name(binding);
        let a = pos.to_lsp(text!, loc.line, site.col);
        for decl in scope.index_src(text!, loc.file).decls {
            if decl.name != name || decl.line != a.line || decl.ch != a.character { continue }
            return some({ file: loc.file, line: loc.line, col: site.col, name: name,
                top: decl.depth == 0 && decl.kind != scope.D_PARAM, parameter: decl.kind == scope.D_PARAM, scope_start: decl.scope_start })
        }
        // Loop and arrow parameters are real compiler bindings even when
        // the outline has no entry. Reject synthetic or unlocated names.
        let row = pos.line_bytes(text!, loc.line);
        if row[site.col - 1:site.col - 1 + len(name)] == name {
            return some({ file: loc.file, line: loc.line, col: site.col, name: name,
                top: false, parameter: false, scope_start: -2 })
        }
    }
    none
}

// File, source line and byte column are converted to UTF-16 only after
// merging duplicate hits from entry points sharing an imported module.
def binding_rows(pr: Prepared, target: BindingTarget, binding: str) -> [json.Val] {
    let rows: [json.Val] = [];
    for site in pr.sites {
        if site.binding != binding { continue }
        let loc = origin_position(pr.origin, site.line);
        rows += json[loc.file, loc.line, site.col, site.declaration]
    }
    if target.top {
        for imp in pr.origin.scope.bindings {
            if imp.target < 0 || imp.member != target.name || pr.origin.files[imp.target] != target.file { continue }
            let file = pr.origin.files[imp.file];
            if let some(text) = source_read(file) {
                let row = pos.line_bytes(text, imp.source_line);
                let col = imp.member_col + len(row) - len(row.trim_start());
                rows += json[file, imp.source_line, col, false]
            }
        }
    }
    rows
}

// Isolate resolver exits in broken callers and leave the active document's
// checker tables intact. Only matched positions cross the pipe.
def caller_rows(file: str, target: BindingTarget, pack: str) -> [json.Val]? {
    let text = source_read(file);
    if text == none || !text!.contains(target.name) { return some([]) }
    let pipe = metapass.pipe_fds();
    if !pipe.ok { return none }
    let pid = syscall(hostos.nr(57), 17, 0, 0, 0, 0);
    if pid == 0 {
        fs.close(fs.from_fd(pipe.rfd));
        if let some(pr) = diag.xref_for(text!, path.dirname(file), file, pack, true) {
            for site in pr.sites {
                if !site.declaration || site.col != target.col || binding_name(site.binding) != target.name { continue }
                let loc = origin_position(pr.origin, site.line);
                if loc.file == target.file && loc.line == target.line {
                    let rows = binding_rows(pr, target, site.binding);
                    rpc.write_frame(pipe.wfd, json.stringify(json.array(rows)));
                    exit(0)
                }
            }
        }
        exit(1)
    }
    fs.close(fs.from_fd(pipe.wfd));
    let raw = rpc.read_frame(rpc.in_new(), pipe.rfd);
    fs.close(fs.from_fd(pipe.rfd));
    if pid < 0 || wait_pid(pid) != 0 || raw == none { return none }
    if let json.Document doc = json.parse(raw!) { return json.as_arr(doc.value) }
    none
}

def export_rows(target: BindingTarget) -> [json.Val] {
    let out: [json.Val] = [];
    let text = source_read(target.file) ?? "";
    let listing = false;
    for span in scan.scan(text) {
        let name = scope.scan_word(text, span);
        if name == "export" { listing = true }
        else if span.kind == scan.K_punct && text[span.off] == '}' { listing = false }
        else if listing && name == target.name { out += json[target.file, span.line, span.col, false] }
    }
    out
}

def valid_rename(name: str) -> bool {
    if name == "" || name == "_" || name.starts_with("y_") || name in parser.type_word_names() { return false }
    let tokens = scan.scan(name);
    len(tokens) == 1 && tokens[0].kind == scan.K_ident && tokens[0].off == 0 && tokens[0].end == len(name)
}

def binding_result(st: State, id: json.Val, p: { str => json.Val }, method: str,
    doc: Doc, hit: Hit, pr: Prepared, target: BindingTarget, binding: str) -> str {
    let highlights = method == "textDocument/documentHighlight";
    let rename = method == "textDocument/rename";
    if method == "textDocument/prepareRename" {
        if hit.name != target.name || !valid_rename(hit.name) { return serve.result_msg(id, json.nul()) }
        return serve.result_msg(id, json{"range": features.name_range(hit.line, hit.ch, len(hit.name)), "placeholder": hit.name})
    }
    let new_name = json.as_str(serve.field_of(p, "newName")) ?? "";
    if rename && (hit.name != target.name || !valid_rename(new_name) || !valid_rename(hit.name)) {
        return serve.error_msg(id, serve.E_INVALID_PARAMS, "Expected a Y identifier and an editable binding")
    }
    let ctx = serve.members_of(serve.field_of(p, "context"));
    let include = rename || highlights || json.as_bool(serve.field_of(ctx, "includeDeclaration")) == some(true);
    let rows = binding_rows(pr, target, binding);
    if target.top { rows += export_rows(target) }
    if !highlights && (target.top || target.parameter) {
        for file in workspace.importers(st, target.file) {
            if file in pr.origin.files { continue }
            let extra = caller_rows(file, target, st.pack);
            if extra != none { rows += extra! }
            else if rename {
                return serve.error_msg(id, serve.E_INVALID_PARAMS, "Could not verify references in " + file)
            }
        }
    }
    let results: [json.Val] = [];
    let edits: { str => [json.Val] } = {};
    let seen: { str => bool } = {};
    let sources: { str => SrcDoc } = {};
    let indices: { str => FileIdx } = {};
    for row in rows {
        let fields = json.as_arr(row)!;
        let file = json.as_str(fields[0])!;
        let line = json.as_long(fields[1])!;
        let col = json.as_long(fields[2])!;
        if !include && json.as_bool(fields[3])! { continue }
        if highlights && file != doc.path { continue }
        let key = file + ":" + line as str + ":" + col as str;
        if key in seen { continue }
        seen[key] = true;
        if !(file in sources) {
            if let some(text) = source_read(file) { sources[file] = pos.doc_of(text) }
            else { continue }
        }
        let src = sources[file]!;
        let body = pos.doc_line(src, line);
        if col < 1 { continue }
        let end = col - 1;
        while end < len(body) && is_ident_continue(body[end]) { end++ }
        if end < col { continue }
        let name = body[col - 1:end];
        let ch = pos.doc_u16(src, line, col - 1);
        let where = features.name_range(line - 1, ch, len(name));
        let uri = if file == doc.path { doc.uri } else { serve.path_uri(file) };
        if highlights { results += json{"range": where} }
        else if !rename { results += json{"uri": uri, "range": where} }
        else {
            // Keep an explicit local alias and all uses of that alias.
            if name != target.name { continue }
            if !(file in indices) { indices[file] = scope.index_src(src.src, file) }
            let idx = indices[file]!;
            let conflict = false;
            if file == target.file && line == target.line && col == target.col {
                // Include later declarations and sibling parameters, even
                // though they aren't visible at this point in the source.
                for other in idx.decls {
                    if other.name == new_name && other.scope_start == target.scope_start { conflict = true }
                }
            }
            if new_name != name && (conflict || nav.find_decl(idx, new_name, line - 1, ch) != none) {
                return serve.error_msg(id, serve.E_INVALID_PARAMS, "'" + new_name + "' is already in scope")
            }
            if !(uri in edits) { edits[uri] = [] }
            let list = edits[uri]!;
            list += json{"range": where, "newText": new_name}
        }
    }
    if !rename { return serve.result_msg(id, json.array(results)) }
    let changes = json.obj();
    for uri in edits { changes[uri] = json.array(edits[uri]!) }
    serve.result_msg(id, json{"changes": json.object(changes)})
}

def binding_request(st: State, id: json.Val, p: { str => json.Val }, method: str) -> str {
    let uri = serve.str_field(serve.field_of(p, "textDocument"), "uri");
    if let some(doc) = serve.doc_get(st, uri) {
        let at = serve.request_position(p);
        let col = pos.from_lsp(doc.text, at.line, at.character);
        if let some(hit) = nav.ident_at(serve.doc_spans(doc), doc.text, scan.off_at(doc.text, at.line + 1, col)) {
            if let some(pr) = serve.xref_of(st, doc) {
                let line = xref.indexed_line(pr.mine, hit.line + 1);
                let binding = binding_at(pr, line, pos.from_lsp(doc.text, hit.line, hit.ch));
                if let some(target) = binding_target(pr, binding) {
                    return binding_result(st, id, p, method, doc, hit, pr, target, binding)
                }
            }
        }
    }
    if method == "textDocument/prepareRename" { return serve.result_msg(id, json.nul()) }
    if method == "textDocument/rename" { return serve.error_msg(id, serve.E_INVALID_PARAMS, "No editable binding here") }
    serve.result_msg(id, json.array([]))
}

export { binding_request };
