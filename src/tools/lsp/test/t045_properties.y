// Exercise the protocol, including exactly which receiver declaration won.
import json;
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";
import fmt from "../../../y/lsp/fmt.y";
import scan from "../../../y/lsp/scan.y";
import sym from "../../../y/lsp/sym.y";
import pos from "../../../y/lsp/pos.y";

let uri = "file:///tmp/ylsp/t045.y";
let st = serve.server_state("/tmp/ylsp", "", 0);
let rows: [str] = [];
let version = 0;
def load(lines: [str]) -> void {
    rows = lines;
    version++;
    let text = join(lines, "\n");
    let p = json{ "textDocument": { "uri": uri, "version": version, "text": text }, "contentChanges": [{ "text": text }] };
    if version == 1 { serve.note_open(st, serve.params_of(p)) } else { serve.note_change(st, serve.params_of(p)) }
}

def ask(method: str, line: long, word: str) -> json.Val {
    let ch = word == "" ? len(rows[line]) : rows[line].index_of(word);
    assert ch >= 0;
    let p = json{ "textDocument": { "uri": uri }, "position": { "line": line, "character": ch } };
    let raw = dispatch.doc_request(st, json.num(1), "textDocument/" + method, serve.params_of(p));
    if let { value: doc } = json.parse(raw) { return field(doc, "result") }
    json.nul()
}

def field(v: json.Val, key: str) -> json.Val { serve.field_of(serve.members_of(v), key) }
def hover(line: long, word: str) -> str {
    serve.str_field(field(ask("hover", line, word), "contents"), "value")
}
def items(line: long, word: str, label: str) -> [json.Val] {
    json.as_arr(field(ask("completion", line, word), "items"))!.filter(i => serve.str_field(i, "label") == label)
}
def one(line: long, word: str, label: str, kind: long) -> bool {
    let hits = items(line, word, label);
    len(hits) == 1 && serve.long_field(hits[0], "kind") == kind && serve.str_field(field(hits[0], "textEdit"), "newText") == label
}
def definition_row(line: long, word: str) -> str {
    let hit = ask("definition", line, word);
    let start = field(field(hit, "range"), "start");
    let path = serve.uri_path(serve.str_field(hit, "uri"));
    if path == "" { return "" }
    let row = pos.line_bytes(source_read(path)!, serve.long_field(start, "line") + 1);
    let col = serve.long_field(start, "character");
    assert row[col:].starts_with(word);
    row
}

load([
    "type Point = value { x: long, y: long }",
    "type Box = { actual: Point }",
    "/** Current location. */",
    "def (b: Box) get position() -> Point { b.actual }",
    "def (b: Box) set position(p: Point) -> void { b.actual = p }",
    "def (p: Point) get count() -> long { p.x + p.y }",
    "def (b: Box) get(a: str) -> str { a }",
    "def (b: Box) get(a: long) -> long { a }",
    "def (b: Box) set(value: long) -> void { b.actual.x = value }",
    "let b: Box = { actual: { x: 1, y: 2 } }",
    "let n = b.position.x",
    "b.position.x += 2",
    "b.position = { x: 4, y: 5 }",
    "println(b.get(1), b.get(\"ok\"))",
    "b.set(3)",
    "println(b.position.count)",
    "let result = b.get(\"s\")"
    ]);
println("properties: ", one(10, "position", "position", 10), " ", one(12, "position", "position", 10), " ", one(10, "x", "count", 10));
println("fields: ", one(10, "x", "x", 5), " ", one(11, "x", "y", 5), " ", one(12, "position", "actual", 5));
println("not free: ", len(items(10, "let", "position")) == 0);
println("methods: ", one(13, "get", "get", 2), " ", one(14, "set", "set", 2));
println("keyword help: ", hover(0, "value").contains("copied"), " ", hover(3, "get").contains("read accessor"), " ", hover(4, "set").contains("write accessor"));
println("read: ", hover(10, "position").contains("position: Point  [get, set]"), " ", hover(10, "position").contains("Current location."));
println("write: ", hover(12, "position").contains("position: Point  [get, set]"), " ", hover(4, "position").contains("position: Point  [get, set]"));
println("value: ", hover(0, "Point").contains("value, 16 B"), " ", hover(0, "x").contains("x: long @ byte 0"), " ", hover(10, "x").contains("x: long @ byte 0"));
println("getter: ", hover(15, "count").contains("count: long  [get]"), " ", definition_row(15, "count") == rows[5]);
println("definition: ", definition_row(10, "position") == rows[3], " ", definition_row(11, "position") == rows[4], " ", definition_row(12, "position") == rows[4], " ", definition_row(10, "x") == rows[0]);
println("overloads: ", definition_row(13, "get") == rows[7], " ", definition_row(16, "get") == rows[6], " ", definition_row(14, "set") == rows[8]);
println("pair highlights: ", len(json.as_arr(ask("documentHighlight", 10, "position"))!));
let data = json.as_arr(field(ask("semanticTokens/full", 0, "type"), "data"))!;
let line = 0;
let ch = 0;
let i = 0;
let tokens: [str] = [];
let names = ["value", "x", "get", "set", "position", "count"];
while i + 4 < len(data) {
    let dl = json.as_long(data[i])!;
    line += dl;
    if dl > 0 { ch = 0 }
    ch += json.as_long(data[i + 1])!;
    let word = rows[line][ch:ch + json.as_long(data[i + 2])!];
    if word in names { tokens += word + ":" + json.as_long(data[i + 3])! as str }
    i += 5
}
println("tokens: ", join(tokens, " "));
let outline = sym.symbols(pos.doc_of(join(rows, "\n")));
println("outline: ", len(outline.filter(s => s.kind == 7)), " ", len(outline.filter(s => s.kind == 6)));
let code = "type V=value{x:long}\ndef(b:Box)get v()->V{b.actual}\ndef(b:Box)set v(value:V)->void{b.actual=value}\nlet set=1;let get=2;let value=get+set;let s=set{get,value}\n";
let formatted = fmt.fmt(code)!;
println("format: ", formatted.contains("type V = value { x: long }") && formatted.contains("def (b: Box) get v()") && formatted.contains("set v(value: V)") && fmt.fmt(formatted)! == formatted);
println("context: ", join(scan.scan(formatted).filter(s => s.kind == scan.K_contextual).map(s => formatted[s.off:s.end]), " "));
println("ordinary value: ", !scan.scan("if let some(n) = value { print(n) }").some(s => s.kind == scan.K_contextual));

load(rows + ["let free = get(b, \"first\")", "let callback: (Box, str) -> str = get"]);
println("free overload: ", definition_row(17, "get") == rows[6], " ", definition_row(18, "get") == rows[6], " ", hover(17, "get").contains("b: Box, a: str"));
println("overload highlights: ", len(json.as_arr(ask("documentHighlight", 17, "get"))!));
let module_rows = rows[:10];
load(module_rows + "b.position.");
println("trailing dot: ", one(10, "", "y", 5), " ", one(10, "", "count", 10));
serve.note_open(st, serve.params_of(json{ "textDocument": { "uri": "file:///tmp/ylsp/props.y", "version": 1, "text": join(module_rows, "\n") } }));
load(["import props from \"./props.y\";", "let n = props.b.position.x"]);
println("import: ", definition_row(1, "position") == module_rows[3], " ", definition_row(1, "x") == module_rows[0], " ", len(items(1, "b", "position")) == 0);
load(["type Gauge = { actual: long }", "def (g: Gauge) set amount(n: long) -> void { g.actual = n }", "let g: Gauge = { actual: 0 }", "g.amount = 2"]);
println("setter: ", one(3, "amount", "amount", 10), " ", hover(3, "amount").contains("amount: long  [set]"), " ", definition_row(3, "amount") == rows[1]);

load(["let x = 2", "type Point = value /* inline */ { x: long }", "def (p: Point) get callback() -> (long) -> long { (n: long) => n }", "let p: Point = { x }", "let f = p.callback"]);
println("shadow: ", hover(1, "x").contains("x: long @ byte 0"), " ", definition_row(1, "x") == rows[1]);
println("callback: ", one(4, "callback", "callback", 10), " ", hover(4, "callback").contains("(long) -> long  [get]"));

load(["import std.scene;", "let w = new scene.World()", "let b = w.group()", "let n = b.position.x", "b.position.x += 2.0",
    "let c = w.add(new scene.Camera())", "println(c.position.x)"]);
println("scene: ", one(3, "position", "position", 10), " ", one(3, "x", "z", 5), " ", len(items(1, "World", "position")) == 0);
println("scene hover: ", hover(3, "position").contains("position: spatial.Vec3"), " ", hover(3, "x").contains("x: float"));
println("scene navigation: ", definition_row(3, "position").contains("Node) get position"), " ", definition_row(4, "position").contains("Node) set position"), " ", definition_row(3, "x").contains("type Vec3 = value"));
println("scene overload: ", definition_row(5, "add").contains("add(camera: Camera)"), " ", definition_row(6, "position").contains("CameraNode) get position"));
