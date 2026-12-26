// t041_noalloc -- inferred noalloc in hover and inlay hints, diagnostics, and fmt.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";
import diag from "../../../y/lsp/diag.y";
import fmt from "../../../y/lsp/fmt.y";

let st = serve.server_state(".", "", 0);
let uri = "file:///tmp/lsp-t041.y";
let src = join([
    "def pure(x: long) -> long { x * 2 }",
    "def allocs(n: long) -> [long] { [n] }",
    "def explicit(x: long) noalloc -> long { pure(x) }",
    "println(pure(1), allocs(1).length, explicit(1));",
    "let total = 1;",
    "println(total);"
], "\n");

serve.note_open(st, serve.params_of(json{"textDocument": {"uri": uri, "version": 1, "languageId": "y", "text": src}}));
let doc = json{"uri": uri};

def hover_val(line: long, ch: long) -> str {
    let raw = dispatch.doc_request(st, json.num(1), "textDocument/hover",
        serve.params_of(json{"textDocument": doc, "position": {"line": line, "character": ch}}));
    if let { value: parsed } = json.parse(raw) {
        let m = serve.members_of(serve.field_of(serve.members_of(parsed), "result"));
        return serve.str_field(serve.field_of(m, "contents"), "value")
    }
    ""
}
println("pure: ", hover_val(3, 9));
println("allocs: ", hover_val(3, 19));
println("explicit: ", hover_val(3, 38));
println("variable: ", hover_val(5, 9));

let hints_raw = dispatch.doc_request(st, json.num(2), "textDocument/inlayHint",
    serve.params_of(json{"textDocument": doc, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 3, "character": 0}}}));
println("hints: ", hints_raw);

let broken = "def label(n: long) -> str { f\"x {n}\" }\ndef mix(n: long) noalloc -> void { println(label(n)); }\n";
for f in diag.diagnose(broken, ".", "/tmp/lsp-t041-bad.y", "", 0) {
    println("diag ", f.line, ":", f.col, " ", f.msg.split("\n")[0]);
}

let formatted = fmt.fmt("def mix(buf:[float]) noalloc->void{buf[0]=1.0}\ntype S=(long) noalloc->long;\n");
println("fmt:\n", formatted ?? "");
