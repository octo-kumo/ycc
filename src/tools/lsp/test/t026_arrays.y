// t026_arrays -- array members in completion, hover and signature help. Every
// signature in array_help.y is compared with what the checker makes of a call.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";
import arrays from "../../../y/lsp/array_help.y";

let version = 0;
let st = serve.server_state(".", "", 0);
let doc = json{"uri": "file:///tmp/lsp-t026.y"};

def load(text: str) {
    version++;
    let change = json{"textDocument": {"uri": "file:///tmp/lsp-t026.y", "version": version, "languageId": "y", "text": text},
        "contentChanges": [{"text": text}]};
    if version == 1 { serve.note_open(st, serve.params_of(change)) } else { serve.note_change(st, serve.params_of(change)) }
}
def ask(method: str, line: long, character: long) -> str {
    dispatch.doc_request(st, json.num(1), "textDocument/" + method, serve.params_of(json{"textDocument": doc, "position": {"line": line, "character": character}}))
}
// The text between two marks of an answer.
def between(s: str, a: str, b: str) -> str {
    let i = s.index_of(a);
    if i < 0 { return "" }
    let rest = s[i + len(a):];
    rest[:rest.index_of(b)]
}

const CALLS: [(str, str)] = [
    ("map", "map(x => x as str)"), ("filter", "filter(x => x > 1)"), ("reduce", "reduce((a, x) => a + x, 0)"),
    ("find", "find(x => x > 1)"), ("index", "index(2)"), ("all", "all(x => x > 1)"), ("some", "some(x => x > 1)"),
    ("sort", "sort((a, b) => a - b)"), ("sorted", "sorted((a, b) => a - b)"), ("push", "push(4)"), ("pop", "pop()"),
    ("shift", "shift()"), ("unshift", "unshift(4)"), ("remove", "remove(0)"), ("fill", "fill(0)"),
];
println("-- signatures against the checker");
for call in CALLS {
    load("let xs = [1, 2, 3];\nlet r = xs." + call.1 + ";\n");
    let typ = between(ask("hover", 1, 4), "\"value\":\"", "\"").replace("```y\\n", "").split("\\n")[0];
    let sig = between(ask("hover", 1, 12), "```y\\n", "\\n```");
    println(call.0, ": ", sig, " | r is ", typ)
}

println("-- completion");
def offered(line: long, character: long) -> str {
    let parts = ask("completion", line, character).split("\"label\":\"");
    join(parts[1:].map(p => p[:p.index_of("\"")]).sorted((a, b) => a < b ? -1 : 1), " ")
}
load("let xs = [[1.5], [2.5]];\nxs.\n");
println("array: ", offered(1, 3));
println("flat of nested: ", between(ask("completion", 1, 3), "flat(", "\""));
load("let xs = [1];\nxs.fi\n");
println("prefix: ", offered(1, 5));
load("let fixed: [long; 2] = [1, 2];\nfixed.\n");
println("fixed: ", offered(1, 6));

println("-- signature help");
load("let xs = [\"a\"];\nxs.insert(\n");
println(between(ask("signatureHelp", 1, 10), "\"label\":\"", "\""));

println("-- static-rank views, Result handlers and work items");
load("let xs = [1, 2, 3, 4];\nlet v = try xs.view([2, 2]) catch e => { exit(e.code) };\nv.\n");
println("view: ", offered(2, 2));
println("shape: ", between(ask("hover", 1, 4), "\"value\":\"", "\""));
load("def parse(n: long) { if n < 0 { fail \"negative\" } n + 1 }\nlet result = parse(1);\nresult.fold(x => x, e => len(e));\n");
println("inferred: ", between(ask("hover", 0, 4), "\"value\":\"", "\""));
println("fold: ", between(ask("hover", 2, 8), "```y\\n", "\\n```"));
println("hint: ", ask("inlayHint", 0, 0).contains(" -> Result<long, str>"));
load("def fill(w: WorkItem, xs: [i32]) compute -> void {\n    w.\n}\n");
println("work: ", offered(1, 6));
