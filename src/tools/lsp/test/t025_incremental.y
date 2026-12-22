// Compare the editor's incremental spans and compiler tokens with fresh scans.
import json;
import serve from "../../../y/lsp/serve.y";
import scan from "../../../y/lsp/scan.y";

let state = serve.server_state(".", "", 0);
let uri = "file:///tmp/incremental.y";
let first = "let x = 1; /* 😀 */ let y = x;\nprint(y);";
serve.doc_put(state, uri, serve.uri_path(uri), first, 1);
let before = state.docs[uri]!;
let stamp = serve.doc_spans(before)[0];
println("first type: ", serve.inferred_at(state, before, 1, 6));
let changes = json[
    {"range": {"start": {"line": 0, "character": 14}, "end": {"line": 0, "character": 16}}, "text": "note"},
    {"range": {"start": {"line": 0, "character": 18}, "end": {"line": 0, "character": 18}}, "text": "!"}
];
let text = serve.changed_text(first, changes)!;
println("batched: ", text);
serve.doc_put(state, uri, before.path, text, 2);
let d = state.docs[uri]!;
let indexed = serve.xref_of(state, d)!;
println("reused prefix: ", d.analysis.program.reused > 0 && len(indexed.sites) > 0);
let edits = [text.replace("note!", "hello"), text.replace("= x;", "= \"x\";"), "let x = 1; /*\nunterminated", first];
let agree = true;
for i in 0..len(edits) {
    let next = edits[i];
    serve.doc_put(state, uri, before.path, next, 3 + i);
    let doc = state.docs[uri]!;
    if i == 0 { println("comment kept type table: ", doc.analysis.ready) }
    let current = serve.doc_spans(doc);
    let fresh = scan.scan(next);
    if len(current) != len(fresh) { agree = false; continue }
    for j in 0..len(current) {
        let a = current[j];
        let b = fresh[j];
        if a.off != b.off || a.end != b.end || a.kind != b.kind || a.line != b.line || a.col != b.col { agree = false }
    }
    println("type [", serve.inferred_at(state, doc, 1, 6), "]");
    if doc.analysis.index == none { continue }
    let program = doc.analysis.program;
    let full = lexer.tokenize(program.text);
    if len(full) != len(program.tokens) { agree = false; continue }
    for j in 0..len(full) {
        let a = full[j];
        let b = program.tokens[j];
        if a.t != b.t || a.v != b.v || a.off != b.off || a.end != b.end || a.line != b.line || a.col != b.col { agree = false }
    }
}
println("matches fresh: ", agree && stamp.off == 0);
serve.doc_put(state, "file:///tmp/other.y", "/tmp/other.y", "let unrelated = 4;", 1);
println("unrelated file kept type table: ", state.docs[uri]!.analysis.ready);
