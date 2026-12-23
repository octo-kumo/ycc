// t037_enums -- an enum in completion and hover: cases after its name and in a
// pattern, what every value offers, and the same through another name.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";

let version = 0;
let st = serve.server_state(".", "", 0);
let doc = json{"uri": "file:///tmp/lsp-t037.y"};
const HEAD = "enum Color { Red, Green, Blue }\nenum Shape(id: long) { Circle { r: long }, Dot }\ntype C = Color;\n";

def load(text: str) {
    version++;
    let change = json{"textDocument": {"uri": "file:///tmp/lsp-t037.y", "version": version, "languageId": "y", "text": HEAD + text},
        "contentChanges": [{"text": HEAD + text}]};
    if version == 1 { serve.note_open(st, serve.params_of(change)) } else { serve.note_change(st, serve.params_of(change)) }
}
def ask(method: str, line: long, character: long) -> str {
    dispatch.doc_request(st, json.num(1), "textDocument/" + method, serve.params_of(json{"textDocument": doc, "position": {"line": line + 3, "character": character}}))
}
// The labels offered at the end of `text`'s line `line`, each with its kind.
def offered(text: str, line: long, only: long = 0) {
    load(text);
    let parts = ask("completion", line, text.split("\n")[line].length).split("\"label\":\"");
    let labels: [str] = [];
    for p in parts[1:] {
        let kind = p[p.index_of("\"kind\":") + 7:];
        kind = kind[:kind.index_of(",")];
        if only == 0 || kind == only as str { labels += p[:p.index_of("\"")] + ":" + kind }
    }
    println(text.split("\n")[line], " -> ", join(labels, " "))
}
offered("let a = 1;\nColor.\n", 1);
offered("let a = Color.\n", 0);
offered("let a = Color.G\n", 0);
offered("let a = C.\n", 0);
offered("println(Shape.\n", 0);
offered("let c = Color.Red;\nc.\n", 1);
offered("def f(s: Shape) {\n    s.\n}\n", 1);
offered("def f(c: Color) -> long {\n    match c { \n}\n", 1, 20);
offered("def f(c: Color) -> long {\n    match c { Red => 1, G\n}\n", 1, 20);
offered("def f(c: Color?) -> long {\n    match c { some(\n}\n", 1, 20);
offered("type P = { c: Color };\ndef f(p: P) -> long {\n    match p.c { Red | \n}\n", 2, 20);
offered("def f(c: Color) -> bool {\n    c is \n}\n", 1, 20);
offered("def f(c: Color) -> long {\n    match c { Red => \n}\n", 1, 20);

println("-- hover");
load("let c = Color.Red;\nprintln(c.name(), Color.names, Shape.Circle { id: 1, r: 2 });\n");
def at(line: long, character: long) { println(ask("hover", line, character)) }
at(0, 9); at(0, 15); at(1, 11); at(1, 25); at(1, 38);
