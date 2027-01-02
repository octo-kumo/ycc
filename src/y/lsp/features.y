// Editor annotations share the same token positions and type table as hover.
import json;
import types from "../types.y";
import serve from "./serve.y";
import pos from "./pos.y";
import scan from "./scan.y";
import lexer from "../lexer.y";
import scope from "./scope.y";
import nav from "./nav.y";
import enums from "./enum_help.y";
import argbind from "../arguments.y";

type RequestRange = { first: long, last: long };
def point_key(point: json.Val) -> long {
    scope.pos_key(serve.long_field(point, "line"), serve.long_field(point, "character"))
}

def request_range(p: { str => json.Val }) -> RequestRange {
    let r = serve.members_of(serve.field_of(p, "range"));
    if len(r) == 0 { return { first: 0, last: 9223372036854775807 } }
    { first: point_key(serve.field_of(r, "start")), last: point_key(serve.field_of(r, "end")) }
}

def name_range(line: long, ch: long, size: long) -> json.Val {
    json{"start": serve.lsp_pos(line, ch), "end": serve.lsp_pos(line, ch + size)}
}

def feature_doc(st: State, p: { str => json.Val }) -> Doc? {
    serve.doc_get(st, serve.str_field(serve.field_of(p, "textDocument"), "uri"))
}

// Indexes in the semanticTokensProvider legend.
def semantic_class(kind: long) -> long {
    if kind == scope.D_DEF { 1 }
    else if kind == scope.D_PARAM { 2 }
    else if kind == scope.D_TYPE { 3 }
    else if kind == scope.D_PROPERTY { 4 }
    else if kind == scope.D_METHOD { 5 }
    else if kind == scope.D_IMPORT { 6 }
    else if kind == scope.D_TPARAM { 9 }
    else { 0 }
}

def feat_prev_code(spans: [Span], i: long) -> long {
    let p = i - 1;
    while p >= 0 && (spans[p].kind == scan.K_comment || spans[p].kind == scan.K_doc) { p-- }
    p
}

def feat_next_code(spans: [Span], i: long) -> long {
    let n = i + 1;
    while n < len(spans) && (spans[n].kind == scan.K_comment || spans[n].kind == scan.K_doc) { n++ }
    n
}

def feat_unit_has_type(pr: Prepared, modname: str, name: str) -> bool {
    let want = modname + "." + name + "\n";
    for u in pr.units {
        if u.name != modname { continue }
        for entry in u.tys {
            if entry.starts_with(want) { return true }
        }
    }
    false
}

def semantic_tokens(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let data: [json.Val] = [];
    let opened = feature_doc(st, p);
    if opened == none { return serve.result_msg(id, json{"data": []}) }
    let d = opened!;
    let idx = serve.doc_scope(d);
    let names = nav.by_name(idx);
    let at: { long => IdxDecl } = {};
    for decl in idx.decls { at[scope.pos_key(decl.line, decl.ch)] = decl }
    let src = pos.doc_of(d.text);
    let pr = serve.xref_of(st, d);
    let primitives = parser.type_word_names();
    let result_types = parser.result_type_names();
    let selection = request_range(p);
    let last_line = 0;
    let last_ch = 0;
    let base_spans = serve.doc_spans(d);
    let member_decls: { long => long } = {};
    for decl in idx.decls {
        if decl.kind != scope.D_TYPE || decl.order <= 0 || decl.order >= len(base_spans) { continue }
        let prev_kw = feat_prev_code(base_spans, decl.order);
        if prev_kw >= 0 && d.text[base_spans[prev_kw].off:base_spans[prev_kw].end] == "enum" {
            for ci in scope.case_names(base_spans, d.text, decl.order) {
                let cs = base_spans[ci];
                let cch = pos.doc_u16(src, cs.line, cs.col - 1);
                member_decls[scope.pos_key(cs.line - 1, cch)] = 8
            }
        } else {
            for fi in scope.value_fields(base_spans, d.text, decl.order) {
                let f = base_spans[fi];
                member_decls[scope.pos_key(f.line - 1, pos.doc_u16(src, f.line, f.col - 1))] = 4
            }
        }
    }
    let spans = scan.field_spans(d.text, base_spans);
    let dot_ops = [".", "?."];
    let sync_types = ["mutex", "sem"];
    let sync_calls = ["spawn", "fork", "try_lock", "join", "post", "wait"];
    let tok_kinds = [scan.K_ident, scan.K_keyword, scan.K_contextual, scan.K_number];
    for i in 0..len(spans) {
        let s = spans[i];
        if !(s.kind in tok_kinds) { continue }
        let line = s.line - 1;
        let ch = pos.doc_u16(src, s.line, s.col - 1);
        let key = scope.pos_key(line, ch);
        if key < selection.first || key >= selection.last { continue }
        if len(data) > 0 && (line < last_line || (line == last_line && ch < last_ch)) { continue }
        let name = d.text[s.off:s.end];
        let prev_i = feat_prev_code(spans, i);
        let next_i = feat_next_code(spans, i);
        let member = prev_i >= 0 && d.text[spans[prev_i].off:spans[prev_i].end] in dot_ops;
        let kind = 0;
        let flags = 0;
        if s.kind == scan.K_number {
            kind = 10
        } else if s.kind == scan.K_keyword {
            kind = member ? 5 : 7
        } else if s.kind == scan.K_contextual {
            let next_lp = next_i < len(spans) && spans[next_i].kind == scan.K_punct && d.text[spans[next_i].off] == '(';
            if name in sync_types {
                kind = next_lp ? 1 : 3;
                flags = 4
            } else if name in sync_calls && next_lp {
                kind = 1;
                flags = 4
            } else if name == "self" {
                let sdecl = at[key];
                if sdecl == none { sdecl = nav.resolve_decl(names, idx, name, line, ch) }
                if sdecl != none {
                    kind = semantic_class(sdecl!.kind);
                    if at[key] != none { flags = 1 }
                } else { kind = 7 }
            } else {
                kind = 7
            }
        } else {
            let sl = if pr == none { 0 } else { xref.indexed_line(pr!.mine, s.line) };
            let decl = at[key];
            flags = if decl == none { 0 } else { 1 };
            if !member && decl == none { decl = nav.resolve_decl(names, idx, name, line, ch) }
            if sl > 0 && argbind.arg_is_label(sl, s.col) { kind = 2 }
            else if prev_i >= 0 && spans[prev_i].kind == scan.K_contextual && d.text[spans[prev_i].off:spans[prev_i].end] == "test" {
                kind = 1;
                flags = 1
            } else if key in member_decls {
                kind = member_decls[key]!;
                flags = 1
            } else if decl != none {
                kind = semantic_class(decl!.kind);
                if decl!.kind == scope.D_CONST { flags += 2 }
                if decl!.kind == scope.D_SELECTED && sl > 0 && expr_type(sl, s.col).k == K.tfunc { kind = 1 }
            } else if member {
                kind = 4;
                let obj_i = prev_i > 0 ? feat_prev_code(spans, prev_i) : -1;
                let obj_name = obj_i >= 0 ? d.text[spans[obj_i].off:spans[obj_i].end] : "";
                if pr != none && obj_name != "" && enums.enum_cases(enums.enum_type(obj_name)).some(c => c.name == name) {
                    kind = 8
                } else if sl > 0 && method_at(sl, s.col) != "" {
                    kind = parser.accessor_kind(method_at(sl, s.col)) == "" ? 5 : 4
                } else if obj_name in idx.imports {
                    let mod_real = idx.imports[obj_name]!.name;
                    if pr != none && feat_unit_has_type(pr!, mod_real, name) { kind = 3 }
                    else if (next_i < len(spans) && d.text[spans[next_i].off] == '(') || (sl > 0 && expr_type(sl, s.col).k == K.tfunc) { kind = 1 }
                } else if next_i < len(spans) && d.text[spans[next_i].off] == '(' {
                    kind = 5
                }
            } else if name in primitives { kind = 3; flags = 4 }
            else if name in result_types { kind = name == "Result" ? 3 : 8; flags = 4 }
            else if is_intrinsic_name(name) || name == "readline" || name == "type" { kind = 1; flags = 4 }
            else if sl > 0 && expr_type(sl, s.col).k == K.tfunc { kind = 1 }
            else if sl > 0 && types.of_enum(types.unfold(expr_type(sl, s.col))) { kind = 8 }
            else if sl == 0 || expr_type(sl, s.col).k == K.tunk { continue }
        }
        data += json.num(line - last_line);
        data += json.num(if line == last_line { ch - last_ch } else { ch });
        data += json.num(s.end - s.off);
        data += json.num(kind);
        data += json.num(flags);
        last_line = line;
        last_ch = ch
    }
    serve.result_msg(id, json{"data": json.array(data)})
}

def action_allowed(ctx: { str => json.Val }, kind: str) -> bool {
    if let some(only) = json.as_arr(serve.field_of(ctx, "only")) {
        for item in only {
            let prefix = json.as_str(item) ?? "";
            if prefix == "" || kind == prefix || kind.starts_with(prefix + ".") { return true }
        }
        return false
    }
    true
}

def single_edit(uri: str, where: json.Val, text: str) -> json.Val {
    let changes = json.obj();
    changes[uri] = json[{"range": where, "newText": text}];
    json{"changes": json.object(changes)}
}

// A single source for type hints and the corresponding explicit annotation.
def annotation_items(st: State, d: Doc, selection: RequestRange, actions: bool) -> [json.Val] {
    let out: [json.Val] = [];
    let prepared = serve.xref_of(st, d);
    if prepared == none { return out }
    let src = pos.doc_of(d.text);
    let spans = serve.doc_spans(d);
    for decl in serve.doc_scope(d).decls {
        if (decl.kind == scope.D_DEF || decl.kind == scope.D_METHOD) {
            let sl = xref.indexed_line(prepared!.mine, decl.line + 1);
            let eff = prepared!.promises[sl] ?? 0;
            let inferred = "";
            if sl > 0 && decl.order < len(spans) {
                let ft = expr_type(sl, spans[decl.order].col);
                if ft.k == K.tfunc {
                    let ret = (ft as TFunc).ret;
                    if ret.k == K.tunion && types.try_parts(ret).err.k != K.tnone { inferred = " -> " + tstr(ret); }
                }
            }
            if eff == 0 && inferred == "" { continue }
            let open_i = -1;
            let j = decl.order + 1;
            while (j < len(spans) && j < decl.order + 60) {
                let txt = d.text[spans[j].off:spans[j].end];
                if (spans[j].kind == scan.K_punct && txt == "(") { open_i = j; break; }
                else if (spans[j].kind == scan.K_punct && txt == "{") { break; };
                j++;
            };
            if (open_i < 0) { continue; };
            let close_i = -1;
            let pd = 0;
            let k = open_i;
            while (k < len(spans)) {
                let txt = d.text[spans[k].off:spans[k].end];
                if (spans[k].kind == scan.K_punct && txt == "(") { pd++; }
                else if (spans[k].kind == scan.K_punct && txt == ")") {
                    pd--;
                    if (pd == 0) { close_i = k; break; };
                };
                k++;
            };
            if (close_i < 0) { continue; };
            let have = 0;
            let r = close_i + 1;
            while (r < len(spans) && r < close_i + 12) {
                let txt = d.text[spans[r].off:spans[r].end];
                if (spans[r].kind == scan.K_punct && (txt == "{" || txt == ";")) { break; }
                else if (spans[r].kind == scan.K_operator && txt == "->") { inferred = ""; break; }
                else { have = have | parser.promise_bit(txt); };
                r++;
            };
            let missing_bits = parser.promise_expand(eff) & ~parser.promise_expand(have);
            if missing_bits == 0 && inferred == "" { continue }
            let badge = parser.promise_badges(missing_bits);
            let words = parser.promise_words(missing_bits);
            let ctok = spans[close_i];
            let cline = ctok.line - 1;
            let cch = pos.doc_u16(src, ctok.line, ctok.end - src.starts[ctok.line - 1]);
            let ckey = scope.pos_key(cline, cch);
            let hint = (badge == "" ? "" : " " + badge) + inferred;
            if actions && missing_bits == 0 { continue }
            if actions {
                let start = scope.pos_key(decl.line, decl.ch);
                if ckey < selection.first || start > selection.last { continue }
                let edit = single_edit(d.uri, name_range(cline, cch, 0), " " + words);
                let title = "Add '" + words + "' to '" + decl.name + "'";
                out += json{"title": title, "kind": "refactor.rewrite", "edit": edit}
            } else {
                if ckey < selection.first || ckey >= selection.last { continue }
                out += json{"position": serve.lsp_pos(cline, cch), "label": hint, "kind": 1}
            };
            continue;
        };
        if !(decl.kind in [scope.D_LET, scope.D_CONST, scope.D_PARAM]) || decl.name == "_" { continue }
        let i = decl.order;
        if i + 1 >= len(spans) { continue }
        let next = d.text[spans[i + 1].off:spans[i + 1].end];
        if next != "=" && !(decl.kind == scope.D_PARAM && next in [",", ")"]) { continue }
        let key = scope.pos_key(decl.line, decl.ch);
        let end = key + len(decl.name);
        if actions {
            let start = key;
            if decl.kind != scope.D_PARAM && i > 0 {
                let keyword = spans[i - 1];
                start = scope.pos_key(keyword.line - 1, pos.doc_u16(src, keyword.line, keyword.col - 1))
            }
            if end < selection.first || start > selection.last { continue }
        } else if end < selection.first || end >= selection.last { continue }
        let tok = spans[i];
        let sl = xref.indexed_line(prepared!.mine, tok.line);
        if sl <= 0 { continue }
        let typ = expr_type(sl, tok.col);
        if typ.k in [K.tunk, K.tnone, K.tvoid] { continue }
        let label = ": " + tstr(typ);
        if len(label) > 120 || label.contains("<error>") || label.contains("<missing") || label.contains("$") { continue }
        let ch = decl.ch + len(decl.name);
        if actions {
            let edit = single_edit(d.uri, name_range(decl.line, ch, 0), label);
            let title = "Add type annotation to '" + decl.name + "'";
            out += json{"title": title, "kind": "refactor.rewrite", "edit": edit}
        } else {
            out += json{"position": serve.lsp_pos(decl.line, ch), "label": label, "kind": 1}
        }
    }
    if !actions {
        for tok in spans {
            if !(tok.kind in [scan.K_number, scan.K_string, scan.K_char, scan.K_keyword]) { continue }
            let sl = xref.indexed_line(prepared!.mine, tok.line);
            let param = argbind.arg_hint(sl, tok.col);
            if param == "" || param == "_" { continue }
            let ch = pos.doc_u16(src, tok.line, tok.col - 1);
            let key = scope.pos_key(tok.line - 1, ch);
            if key < selection.first || key >= selection.last { continue }
            let label = param + ":";
            out += json{"position": serve.lsp_pos(tok.line - 1, ch), "label": label, "kind": 2, "paddingRight": true}
        }
    }
    out
}

def quick_fixes(d: Doc, ctx: { str => json.Val }, selection: RequestRange) -> [json.Val] {
    let out: [json.Val] = [];
    let diagnostics = serve.field_of(ctx, "diagnostics");
    let tokens = serve.doc_spans(d);
    let src = pos.doc_of(d.text);
    for i in 0..serve.change_count(diagnostics) {
        let issue = serve.change_at(diagnostics, i);
        let msg = serve.str_field(issue, "message");
        if !msg.starts_with("unused ") || d.analysis.findings == none { continue }
        let where = serve.members_of(serve.field_of(serve.members_of(issue), "range"));
        let key = point_key(serve.field_of(where, "start"));
        if key < selection.first || key > selection.last { continue }
        for j in 0..len(tokens) {
            let tok = tokens[j];
            if tok.line - 1 != key / 1000000 || j + 1 >= len(tokens) { continue }
            let start = pos.doc_to_lsp(src, tok.line, tok.col);
            if scope.pos_key(start.line, start.character) != key { continue }
            let current = d.analysis.findings!.some(f => f.file == d.path && f.line == tok.line && f.col == tok.col && f.msg == msg);
            if !current { continue }
            let word = scope.scan_word(d.text, tok);
            let name = tokens[j + 1];
            let local = scope.scan_word(d.text, name);
            let title = "";
            let edit = json.nul();
            if (word == "let" && msg == "unused variable '" + local + "'") ||
                (word == "const" && msg == "unused constant '" + local + "'") {
                let a = pos.doc_to_lsp(src, name.line, name.col);
                title = "Discard unused binding '" + local + "'";
                edit = single_edit(d.uri, name_range(a.line, a.character, len(local)), "_")
            } else if word == "import" {
                let imp = scan.scan_import(d.text, tokens, j);
                if imp.spec.error != "" || len(imp.spec.items) != 1 || imp.spec.items[0].member != "" { continue }
                if msg != "unused import '" + imp.spec.items[0].local + "'" { continue }
                let last = tokens[imp.next - 1];
                if last.kind == scan.K_comment { continue }
                title = "Remove unused import";
                let width = pos.doc_u16(src, tok.line, last.end - src.starts[tok.line - 1]) - start.character;
                edit = single_edit(d.uri, name_range(start.line, start.character, width), "")
            }
            if title != "" {
                out += json{"title": title, "kind": "quickfix", "diagnostics": [issue], "edit": edit, "isPreferred": true}
            }
            break
        }
    }
    out
}

def annotations(st: State, id: json.Val, p: { str => json.Val }, actions: bool) -> str {
    let items: [json.Val] = [];
    if let some(d) = feature_doc(st, p) {
        let selection = request_range(p);
        let ctx = serve.members_of(serve.field_of(p, "context"));
        if actions && action_allowed(ctx, "quickfix") {
            if d.analysis.findings == none && serve.change_count(serve.field_of(ctx, "diagnostics")) > 0 {
                d.analysis.findings = some(diag.diagnose_cached(d.text, serve.doc_dir(st, d.path), d.path,
                    st.pack, st.wlevel, d.analysis.program))
            }
            items += quick_fixes(d, ctx, selection)
        }
        if !actions || action_allowed(ctx, "refactor.rewrite") {
            items += annotation_items(st, d, selection, actions)
        }
    }
    serve.result_msg(id, json.array(items))
}

export { semantic_tokens, annotations, name_range };
