// t042_promises -- compact D/N/P/C/T badges, subsumption hiding, and hover expansion.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";

let st = serve.server_state(".", "", 0);
let uri = "file:///tmp/lsp-t042.y";
let src = join([
    "def add_f(a: f32, b: f32) -> f32 { a + b }",
    "def saxpy(i: long, a: f32, x: [f32], y: [f32]) -> void { y[i] = a * x[i] + y[i]; }",
    "def make_arr(n: long) -> [long] { let out: [long] = []; for i in 0..n { out += i; }; out }",
    "def spin(n: long) -> long { let i = 0; while (i < n) { i++; }; i }",
    "println(add_f(1.0, 2.0), make_arr(2).length, spin(1));"
], "\n");

serve.note_open(st, serve.params_of(json{"textDocument": {"uri": uri, "version": 1, "languageId": "y", "text": src}}));
let doc = json{"uri": uri};

let hints_raw = dispatch.doc_request(st, json.num(1), "textDocument/inlayHint",
    serve.params_of(json{"textDocument": doc, "range": {"start": {"line": 0, "character": 0}, "end": {"line": 4, "character": 0}}}));
println(hints_raw);
