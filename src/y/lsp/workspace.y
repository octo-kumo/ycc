// Keep compact file summaries. Discover files lazily, then refresh only
// changed entries. Scanning a directory never runs user meta programs.
import fs;
import io;
import json;
import path;
import serve from "./serve.y";
import scan from "./scan.y";
import scope from "./scope.y";
import pos from "./pos.y";

def workspace_walk(dir: str, files: { str => bool }) {
    match fs.list_dir(dir) {
        { error: _ } => {},
        { value: names } => {
            for name in names {
                if name.starts_with(".") || name in ["node_modules", "target", "build", "dist"] { continue }
                let file = path.join(dir, name);
                if fs.is_dir(file, false) { self(file, files) }
                else if name.ends_with(".y") {
                    match fs.mode(file, false) {
                        { value: bits } => { if (bits & 61440) == 32768 { files[file] = true } },
                        { error: _ } => {}
                    }
                }
            }
        }
    }
}

def workspace_kind(word: str) -> long {
    if word == "def" || word == "ndef" { 12 }
    else if word == "let" { 13 }
    else if word == "const" { 14 }
    else if word == "type" { 23 }
    else if word == "enum" { 10 }
    else { 0 }
}

def workspace_copy(text: str) -> str {
    let buf: [byte] = [];
    for i in 0..len(text) { buf += text[i] }
    from_bytes(buf)
}

def workspace_scan(file: str, text: str, tokens: [Span]) -> WorkspaceFile {
    let entry: WorkspaceFile = { symbols: [], imports: [] };
    let src = pos.doc_of(text);
    let depth = 0;
    let dir = path.dirname(file);
    for i in 0..len(tokens) {
        let tok = tokens[i];
        if tok.kind == scan.K_punct {
            if text[tok.off] == '{' { depth++ }
            else if text[tok.off] == '}' && depth > 0 { depth-- }
            continue
        }
        if depth != 0 { continue }
        let word = scope.scan_word(text, tok);
        if word == "import" {
            let spec = scan.scan_import(text, tokens, i).spec;
            if spec.error == "" && !spec.standard {
                let rel = if spec.path == "" { spec.name + ".y" } else { spec.path };
                let dep = path.join(dir, rel);
                entry.imports += dep
            }
            continue
        }
        let kind = workspace_kind(word);
        if kind == 0 { continue }
        if word == "def" && i + 2 < len(tokens) && tokens[i + 1].kind == scan.K_contextual &&
            text[tokens[i + 1].off:tokens[i + 1].end] == "new" && tokens[i + 2].kind == scan.K_ident {
            let name = tokens[i + 2];
            let ch = pos.doc_u16(src, name.line, name.col - 1);
            entry.symbols += { name: "new " + text[name.off:name.end], kind: 9, line: name.line - 1, ch: ch };
            continue
        }
        let j = scope.method_name_span(tokens, text, i);
        if j >= 0 { kind = scope.scope_accessor(tokens, text, j) == "" ? 6 : 7 } else { j = i + 1 }
        if j >= len(tokens) || tokens[j].kind != scan.K_ident && !(kind == 6 && scope.operator_span(tokens, text, j)) { continue }
        let name = tokens[j];
        let ch = pos.doc_u16(src, name.line, name.col - 1);
        entry.symbols += { name: text[name.off:name.end], kind: kind, line: name.line - 1, ch: ch }
    }
    entry
}

def workspace_refresh(st: State) {
    let w = st.workspace;
    if !w.indexed {
        w.files = {};
        for root in w.roots { workspace_walk(source_path(root), w.dirty) }
        for uri in st.open { w.dirty[source_path(st.docs[uri]!.path)] = true }
        w.indexed = true
    }
    for file in w.dirty {
        let entry: WorkspaceFile = { symbols: [], imports: [] };
        w.files[file] = entry;
        let opened = serve.doc_get(st, serve.path_uri(file));
        if opened != none {
            let live = workspace_scan(file, opened!.text, serve.doc_spans(opened!));
            live.imports = live.imports.map(dep => source_path(dep));
            w.files[file] = live
        } else if file.ends_with(".y") && fs.is_file(file) {
            region {
                if let some(text) = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none }) {
                    let temp = workspace_scan(workspace_copy(file), text, scan.scan(text));
                    heap {
                        for dep in temp.imports { entry.imports += source_path(workspace_copy(dep)) }
                        for s in temp.symbols {
                            entry.symbols += { name: workspace_copy(s.name), kind: s.kind, line: s.line, ch: s.ch }
                        }
                    }
                }
            }
        }
    }
    w.dirty = {}
}

def workspace_symbols(st: State, id: json.Val, p: { str => json.Val }) -> str {
    workspace_refresh(st);
    let needle = json.as_str(serve.field_of(p, "query")) ?? "";
    let query = needle.lower();
    let out: [json.Val] = [];
    for file in st.workspace.files {
        let uri = serve.path_uri(file);
        for symbol in st.workspace.files[file]!.symbols {
            if !symbol.name.lower().contains(query) { continue }
            let start = serve.lsp_pos(symbol.line, symbol.ch);
            let end = serve.lsp_pos(symbol.line, symbol.ch + len(symbol.name));
            out += json{"name": symbol.name, "kind": symbol.kind,
                "location": {"uri": uri, "range": {"start": start, "end": end}}}
        }
    }
    serve.result_msg(id, json.array(out))
}

// Follow reverse import edges transitively, including files that were
// never opened. Binding identities are resolved separately in each unit.
def importers(st: State, file: str) -> [str] {
    workspace_refresh(st);
    let reverse: { str => [str] } = {};
    for f in st.workspace.files {
        for dep in st.workspace.files[f]!.imports {
            if !(dep in reverse) { reverse[dep] = [] }
            let users = reverse[dep]!;
            users += f
        }
    }
    let seen: { str => bool } = {};
    let queue = [source_path(file)];
    seen[queue[0]] = true;
    let i = 0;
    while i < len(queue) {
        if let some(users) = reverse[queue[i]] {
            for f in users {
                if !(f in seen) { queue += f; seen[f] = true }
            }
        }
        i++
    }
    queue[1:]
}

export { workspace_refresh, workspace_symbols, importers };
