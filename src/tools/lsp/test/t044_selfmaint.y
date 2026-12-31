// Self-maintenance drift guards and coverage for server-driven LSP features:
// test blocks, semantic coloring, contextual disambiguation, import/std/generic
// exports, chained members, map/set/union members, and modern declarations.
import json;
import langschema from "../../../y/language_schema.y";
import parser from "../../../y/parser.y";
import types from "../../../y/types.y";
import serve from "../../../y/lsp/serve.y";
import dispatch from "../../../y/lsp/dispatch.y";
import scan from "../../../y/lsp/scan.y";
import scope from "../../../y/lsp/scope.y";
import sym from "../../../y/lsp/sym.y";
import pos from "../../../y/lsp/pos.y";
import arrays from "../../../y/lsp/array_help.y";
import builtinhelp from "../../../y/lsp/builtin_help.y";
import diag from "../../../y/lsp/diag.y";

const URI = "file:///tmp/ylsp/t044.y";

def fresh() -> State { serve.server_state("/tmp/ylsp", "", 0) }

def open_doc(st: State, text: str) -> void {
    let td = json.obj();
    td["uri"] = json.str(URI);
    td["languageId"] = json.str("y");
    td["version"] = json.num(1);
    td["text"] = json.str(text);
    let p = json.obj();
    p["textDocument"] = json.object(td);
    serve.note_open(st, p)
}

def at(line: long, ch: long) -> json.Val {
    json{"textDocument": {"uri": URI}, "position": {"line": line, "character": ch}}
}

def ask(st: State, id: long, method: str, p: json.Val) -> json.Val {
    let raw = dispatch.doc_request(st, json.num(id), method, serve.params_of(p));
    let got = json.parse(raw);
    if let { value: doc } = got { return serve.field_of(serve.members_of(doc), "result") }
    json.nul()
}

def comp_labels(st: State, id: long, line: long, ch: long) -> [str] {
    let res = ask(st, id, "textDocument/completion", at(line, ch));
    let items = serve.field_of(serve.members_of(res), "items");
    let out: [str] = [];
    if let json.Arr a = items {
        for it in a.items {
            out += serve.str_field(it, "label")
        }
    }
    out
}

def hover_val(st: State, id: long, line: long, ch: long) -> str {
    let res = ask(st, id, "textDocument/hover", at(line, ch));
    let c = serve.field_of(serve.members_of(res), "contents");
    serve.str_field(c, "value")
}

// ── 1. Self-maintenance drift guards ────────────────────────────────────
println("-- drift guards");
let missing_builtin_docs: [str] = [];
let missing_builtin_sigs: [str] = [];
for b in langschema.INTRINSICS + "readline" + "type" {
    if b.contains("$") || b.starts_with("#") { continue }
    let info = builtinhelp.builtin_help(b);
    if info.doc == "" { missing_builtin_docs += b }
    if b != "self" && b != "none" && info.signature == "" { missing_builtin_sigs += b }
}
println("missing builtin docs: ", len(missing_builtin_docs));
println("missing builtin sigs: ", len(missing_builtin_sigs));

let missing_kw_docs: [str] = [];
for kw in langschema.RESERVED_WORDS + langschema.CONTEXTUAL_WORDS {
    if builtinhelp.keyword_doc(kw) == "" { missing_kw_docs += kw }
}
println("missing keyword docs: ", len(missing_kw_docs));

let map_t = types.type_node({ k: K.tmap, key: types.type_node({ k: K.tstr }), of: types.type_node({ k: K.tlong }) });
let set_t = types.type_node({ k: K.tset, of: types.type_node({ k: K.tstr }) });
let arr_t = types.type_node({ k: K.tarr, of: types.type_node({ k: K.tlong }) });
let shape_t = types.type_node({ k: K.tshape });
let map_names = arrays.intrinsic_members(map_t).map(m => m.name);
let set_names = arrays.intrinsic_members(set_t).map(m => m.name);
let arr_names = arrays.intrinsic_members(arr_t).map(m => m.name);
let shape_names = arrays.intrinsic_members(shape_t).map(m => m.name);
println("map schema synced: ", langschema.MAP_METHOD_SPECS.all(s => s.name in map_names) && "length" in map_names);
println("set schema synced: ", langschema.SET_METHOD_SPECS.all(s => s.name in set_names) && "length" in set_names);
println("array schema synced: ", langschema.ARRAY_METHOD_SPECS.all(s => s.name == "flat" || s.name in arr_names) && "ptr" in arr_names);
println("shape error code: ", "code" in shape_names);

// ── 2. test {} blocks: diagnostics, hover, completion, outline, tokens ──
println("-- test blocks");
let test_ok_src = join([
    "import test;",
    "test math_suite {",
    "    let v = 42;",
    "    assert v == 42, \"ok\";",
    "    test inner {",
    "        let m = test.mock((x: long) => x + 1);",
    "        let _ = m.f(v);",
    "    }",
    "}",
], "\n");
let ds_ok = diag.diagnose(test_ok_src, "/tmp/ylsp", "/tmp/ylsp/t044_ok.y", "", 0);
println("valid test diagnostics: ", len(ds_ok));

let test_bad_src = "test broken {\n    let x: long = \"nope\";\n    let _ = x;\n}\n";
let ds_bad = diag.diagnose(test_bad_src, "/tmp/ylsp", "/tmp/ylsp/t044_bad.y", "", 0);
println("invalid test error caught: ", ds_bad.some(f => f.kind == 1 && f.line == 2));

let st1 = fresh();
open_doc(st1, test_ok_src);
println("hover inside test: ", hover_val(st1, 1, 3, 11).contains("long"));
let syms = sym.symbols(pos.doc_of(test_ok_src));
let suite = syms.find(s => s.name == "math_suite");
println("test outline hierarchical: ", suite != none && suite!.detail == "test" && suite!.children.some(c => c.name == "inner"));

let tok_res = ask(st1, 2, "textDocument/semanticTokens/full", json{"textDocument": {"uri": URI}});
let tdata = serve.field_of(serve.members_of(tok_res), "data");
let has_test_kw = false;
let has_suite_fn = false;
let has_num = false;
let has_assert_kw = false;
if let json.Arr arr = tdata {
    let ln = 0;
    let ch = 0;
    let i = 0;
    while i + 4 < len(arr.items) {
        let dl = json.as_long(arr.items[i])!;
        let dc = json.as_long(arr.items[i + 1])!;
        let ty = json.as_long(arr.items[i + 3])!;
        let fl = json.as_long(arr.items[i + 4])!;
        ln += dl;
        ch = dl == 0 ? ch + dc : dc;
        if ln == 1 && ch == 0 && ty == 7 { has_test_kw = true }
        if ln == 1 && ch == 5 && ty == 1 && fl == 1 { has_suite_fn = true }
        if ln == 2 && ch == 12 && ty == 10 { has_num = true }
        if ln == 3 && ch == 4 && ty == 7 { has_assert_kw = true }
        i += 5
    }
}
println("semantic test/suite/num/assert: ", has_test_kw, " ", has_suite_fn, " ", has_num, " ", has_assert_kw);

// ── 3. Contextual disambiguation ────────────────────────────────────────
println("-- contextual disambiguation");
let dis_sps = scan.scan("let test = 1; let from = 2; let s = \",\".join([\"a\"]); let r = { test: 1 };");
let dis_bad = dis_sps.filter(s => s.kind == scan.K_contextual);
println("contextual false positives: ", len(dis_bad));

// ── 4. Imports, std unit types, and packed generic std exports ──────────
println("-- imports and std exports");
let imp_src = join([
    "import ",
    "import std.",
    "import fs;",
    "import collections;",
    "import test;",
    "let _a = fs.;",
    "let _b = collections.;",
    "let _c = test.;",
], "\n");
let st2 = fresh();
open_doc(st2, imp_src);
let imp_list = comp_labels(st2, 10, 0, 7);
let std_list = comp_labels(st2, 11, 1, 11);
println("import offers std modules: ", "fs" in imp_list && "json" in imp_list && "test" in imp_list && !("kernel" in imp_list) && !("kmem" in imp_list));
println("import std. offers std modules: ", "fs" in std_list && "collections" in std_list);
let fs_list = comp_labels(st2, 12, 5, 12);
println("fs exports types cleanly: ", "File" in fs_list && "Space" in fs_list && !fs_list.some(x => x.contains("#convert#") || x.ends_with("#new")));
let col_list = comp_labels(st2, 13, 6, 21);
println("collections generic exports: ", "Heap" in col_list && "Deque" in col_list && "Ring" in col_list);
let test_list = comp_labels(st2, 14, 7, 14);
println("test generic exports: ", "mock" in test_list && "Mock" in test_list);

// ── 5. Chained access, map/set/union, generics, ndef, ctor, loops ───────
println("-- members and scope");
let mem_src = join([
    "type A = { id: long, a_only: str };",
    "type B = { id: long, b_only: bool };",
    "type U = A | B;",
    "type Profile = { name: str, age: long };",
    "type User = { profile: Profile };",
    "ndef native_op(x: long) -> long;",
    "type Pt = { x: long };",
    "def new Pt(x: long) { { x: x } }",
    "def id<T>(v: T) -> T { v }",
    "def demo(u: User, m: { str => long }, s: { str }, ab: U, xs: [long]) {",
    "    let _1 = u.profile.;",
    "    let _2 = m.;",
    "    let _3 = s.;",
    "    let _4 = ab.;",
    "    for item in xs { let _ = item; }",
    "    let _5 = xs.map(n => n + 1);",
    "}",
], "\n");
let st3 = fresh();
open_doc(st3, mem_src);
let chain_list = comp_labels(st3, 20, 10, 23);
println("chained u.profile.: ", "name" in chain_list && "age" in chain_list);
let m_list = comp_labels(st3, 21, 11, 15);
println("map completions: ", "get" in m_list && "put" in m_list && "has" in m_list && "length" in m_list);
let s_list = comp_labels(st3, 22, 12, 15);
println("set completions: ", "add" in s_list && "union" in s_list && "subset" in s_list && "length" in s_list);
let u_list = comp_labels(st3, 23, 13, 16);
println("union common fields: ", "id" in u_list && !("a_only" in u_list) && !("b_only" in u_list));

let idx3 = scope.index_src(mem_src, URI);
println("ndef indexed: ", idx3.decls.some(d => d.name == "native_op" && d.kind == scope.D_DEF));
println("tparam indexed: ", idx3.decls.some(d => d.name == "T" && d.kind == scope.D_TPARAM));
println("generic fn param indexed: ", idx3.decls.some(d => d.name == "v" && d.kind == scope.D_PARAM));
println("ctor param indexed: ", idx3.decls.some(d => d.name == "x" && d.kind == scope.D_PARAM && d.line == 7));
println("for-loop var indexed: ", idx3.decls.some(d => d.name == "item" && d.kind == scope.D_LET));
println("arrow param indexed: ", idx3.decls.some(d => d.name == "n" && d.kind == scope.D_PARAM));

let syms3 = sym.symbols(pos.doc_of(mem_src));
println("outline has ndef and ctor: ", syms3.some(s => s.name == "native_op") && syms3.some(s => s.name == "new Pt" && s.kind == 9));

let kw_list = comp_labels(st3, 24, 15, 4);
println("all keywords and builtin types offered: ",
    langschema.RESERVED_WORDS.all(w => w in kw_list) &&
    langschema.CONTEXTUAL_WORDS.all(w => w in kw_list) &&
    parser.type_word_names().all(t => t in kw_list) &&
    parser.result_type_names().all(t => t in kw_list));
println("done");
