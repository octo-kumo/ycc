// t040_literal_names -- a name inside an f-string or a quote has its definition,
// and is found by references and rename like any other use.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";
let st = serve.server_state(".", "", 0);
let doc = json{"uri": "file:///tmp/lsp-t040.y"};
let text = "let name = 1;\nprintln(f\"a {name} b\", name);\nprintln(${ x #{name}# y \"#{name + 1}#\" }$);\n";
serve.note_open(st, serve.params_of(json{"textDocument": {"uri": "file:///tmp/lsp-t040.y", "version": 1, "languageId": "y", "text": text}}));
def ask(method: str, line: long, character: long) -> str {
    let p = json{"textDocument": doc, "position": {"line": line, "character": character}, "newName": "other", "context": {"includeDeclaration": true}};
    dispatch.doc_request(st, json.num(1), "textDocument/" + method, serve.params_of(p))
}
let places = [(0, 5), (1, 14), (2, 16)];
for place in places {
    let (line, ch) = place;
    println(ask("definition", line, ch).split("\"start\":")[1:].map(s => s[:27]), " ", ask("references", line, ch).split("\"range\":").length - 1, " ", ask("rename", line, ch).split("\"newText\":\"other\"").length - 1)
}
println(ask("hover", 2, 16).contains("name"), " ", ask("hover", 2, 13).contains("null"))
