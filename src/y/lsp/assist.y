// Signature help must also work on an
// unfinished call, so it walks lexical spans up to the caret.
import json;
import serve from "./serve.y";
import scan from "./scan.y";
import pos from "./pos.y";
import strm from "./strm.y";
import arrays from "./array_help.y";
import builtinhelp from "./builtin_help.y";

// Split only at commas at the outermost parameter depth. A callback,
// record type or default expression can have its own argument list.
def signature_params(label: str) -> [str] {
    let parts: [str] = [];
    let depth = 0;
    let start = 0;
    for token in scan.scan(label) {
        let t = label[token.off:token.end];
        if t in ["(", "[", "{"] {
            if depth == 0 { start = token.end }
            depth++
        } else if t in [")", "]", "}"] || t == "," {
            if depth == 1 {
                let part = trim(label[start:token.off]);
                if part != "" { parts += part }
                start = token.end
            }
            if t != "," { depth-- }
            if depth == 0 { break }
        }
    }
    parts
}

def signature_help(st: State, id: json.Val, p: { str => json.Val }) -> str {
    let empty = serve.result_msg(id, json.nul());
    let opened = serve.doc_get(st, serve.str_field(serve.field_of(p, "textDocument"), "uri"));
    if opened == none { return empty }
    let doc = opened!;
    let at = serve.request_position(p);
    let off = scan.off_at(doc.text, at.line + 1, pos.from_lsp(doc.text, at.line, at.character));
    let spans = serve.doc_spans(doc);
    let depth = 0;
    let active = 0;
    let open = -1;
    let i = len(spans);
    while i > 0 {
        i--;
        let tok = spans[i];
        if tok.off >= off { continue }
        let t = doc.text[tok.off:tok.end];
        if t in [")", "]", "}"] { depth++ }
        else if t in ["(", "[", "{"] {
            if depth == 0 {
                if t == "(" { open = i }
                break
            }
            depth--
        } else if depth == 0 && t == "," { active++ }
        else if depth == 0 && t == ";" { break }
    }
    if open <= 0 { return empty }
    let name_i = open - 1;
    if spans[name_i].kind == scan.K_operator && doc.text[spans[name_i].end - 1] == '>' {
        let ad = 0;
        let k = name_i;
        while k >= 0 {
            if spans[k].kind == scan.K_operator {
                let a = spans[k].off;
                let b = spans[k].end;
                if b - a == 1 && doc.text[a] == '<' {
                    ad--;
                    if ad == 0 { name_i = k - 1; break }
                } else {
                    let p = a;
                    while p < b && doc.text[p] == '>' { ad++; p++ }
                }
            }
            k--
        }
    }
    if name_i < 0 { return empty }
    let name = spans[name_i];
    if name.kind != scan.K_ident && name.kind != scan.K_contextual { return empty }
    let key = doc.text[name.off:name.end];
    let where = pos.to_lsp(doc.text, name.line, name.col);
    let member = serve.after_dot(doc.text, name.off);
    let found = serve.resolve_name(st, doc, key, member, where.line, where.character,
        serve.member_object_name(doc.text, spans, name.off));
    let label = "";
    let docs = "";
    let own: ArrayHelp? = none;
    if member {
        let col = serve.object_col(doc.text, spans, name.off);
        own = arrays.intrinsic_member(serve.type_of_object(st, doc, where.line, col, name.off), key)
    }
    if own != none && !own!.property {
        label = own!.signature;
        docs = own!.doc
    } else if found != none && found!.dcl.detail.starts_with("(") {
        label = key + found!.dcl.detail;
        docs = found!.dcl.doc
    } else if member && strm.is_method(key) {
        let col = serve.object_col(doc.text, spans, name.off);
        if serve.type_of_object(st, doc, where.line, col, name.off).k != K.tstr { return empty }
        label = strm.sig(key)
    } else if member && found == none {
        let msig = serve.module_member_sig(st, doc, name.off, key);
        if msig == "" || !msig.contains("(") { return empty }
        label = msig
    } else if !member && found == none {
        let info = builtinhelp.builtin_help(key);
        if info.signature == "" { return empty }
        label = info.signature;
        docs = info.doc
    } else { return empty }
    let parameters: [json.Val] = [];
    for part in signature_params(label) {
        let param = json.obj();
        param["label"] = json.str(part);
        parameters += json.object(param)
    }
    let sig = json.obj();
    sig["label"] = json.str(label);
    sig["parameters"] = json.array(parameters);
    if docs != "" { sig["documentation"] = json.str(docs) }
    let reply = json.obj();
    reply["signatures"] = json.array([json.object(sig)]);
    reply["activeSignature"] = json.num(0);
    if active < len(parameters) { reply["activeParameter"] = json.num(active) }
    serve.result_msg(id, json.object(reply))
}

export { signature_help };
