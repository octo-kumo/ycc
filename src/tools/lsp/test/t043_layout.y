import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";

let version = 0;
let st = serve.server_state(".", "", 0);
let doc = json{"uri": "file:///tmp/lsp-t043.y"};

def load(text: str) {
    version++;
    let change = json{"textDocument": {"uri": "file:///tmp/lsp-t043.y", "version": version, "languageId": "y", "text": text},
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

def hover(line: long, column: long) -> void {
    println(between(ask("hover", line, column), "```y\\n", "\\n```").replace("\\n", " | "))
}

load("type Regs = packed { status: u16be, _: u16, flags: u32 }\n" +
    "type Bits = bits u8 { go, mode: 3, _: 4 }\n" +
    "const BASE = 0x1800\n" +
    "let regs = mmio(Regs, BASE + 0x800)\n" +
    "let v = regs.flags\n" +
    "let bits0: Bits = { mode: 4 }\n" +
    "let mode0 = bits0.mode\n" +
    "def read(p: long) -> long { let r = mmio(Regs, p); r.status }\n" +
    "let ptr: *Regs = ptr_from(BASE)\n" +
    "let n = ptr.status\n")
hover(0, 6)
hover(0, 23)
hover(1, 6)
hover(1, 27)
hover(3, 5)
hover(4, 14)
hover(6, 19)
hover(7, 55)
hover(9, 13)
let items = ask("completion", 4, 13).split("\"label\":\"")
println(join(items[1:].map(p => p[:p.index_of("\"")]).sorted((a, b) => a < b ? -1 : 1), " "))
