// t038_patterns -- the names `let` binds through a pattern have a definition,
// operators have parameters, and the outline lists both, and an enum's cases.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";

let st = serve.server_state(".", "", 0);
let doc = json{"uri": "file:///tmp/lsp-t038.y"};
const LINES = [
    "enum Color(z: long = 1) { Red, Green { x: long, y: [long] }, Blue }",
    "type Vec = { x: long };",
    "def (a: Vec) + (b: Vec) -> Vec { { x: a.x + b.x } }",
    "def -(q: Vec) -> Vec { { x: -q.x } }",
    "let (one, two) = (1, \"s\");",
    "println(one, two);",
    "let { left, y: { right } } = { left: 1, y: { right: 2.5 } };",
    "println(left, right);",
    "let some(there) = some(5) else { exit(1) };",
    "println(there);",
    "let v: Vec = { x: 1 };",
];
let text = join(LINES, "\n") + "\n";
serve.note_open(st, serve.params_of(json{"textDocument": {"uri": "file:///tmp/lsp-t038.y", "version": 1, "languageId": "y", "text": text}}));
def ask(method: str, line: long, character: long) -> str {
    dispatch.doc_request(st, json.num(1), "textDocument/" + method, serve.params_of(json{"textDocument": doc, "position": {"line": line, "character": character}}))
}
def after(s: str, mark: str, end: str) -> str {
    let i = s.index_of(mark);
    if i < 0 { return "nothing" }
    let rest = s[i + len(mark):];
    rest[:rest.index_of(end)]
}
def show(line: long, word: str) {
    let at = LINES[line].last_index_of(word);
    println(word, ": ", after(ask("hover", line, at), "```y\\n", "\\n"), " from ", after(ask("definition", line, at), "\"start\":", "}"))
}
show(2, "a.x"); show(2, "b.x"); show(3, "q.x"); show(5, "one"); show(5, "two"); show(7, "left"); show(7, "right"); show(9, "there");
for part in ask("documentSymbol", 0, 0).split("\"name\":\"")[1:] {
    println(part[:part.index_of("\"")], " ", after(part, "\"kind\":", ","))
}
