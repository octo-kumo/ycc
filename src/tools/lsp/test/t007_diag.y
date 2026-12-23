// diag.y -- the diagnostics pipeline: errors and warnings TOGETHER.
//
// The point of this fixture is the difference from the command line.
// native.compile_unit returns before lint when the checker found anything, so
// `ycc` never prints an error and a warning from the same file; an editor must.
// Every case below therefore checks that both kinds come back when both exist.

import diag from "../../../y/lsp/diag.y";

// Imports in the fixture resolve against this directory, where mod.y lives.
const HERE = "src/tools/lsp/test";

let clean = "let x = 1;\nprint(x);\n";
let d0 = diag.diagnose(clean, ".", "main.y", "", 0);
println("clean: " + len(d0) as str);

// ── a type error, and a warning in the same file ────────────────────────
let both = "def f() -> long {\n    let unused = 1;\n    2 + \"s\"\n}\n";
let d1 = diag.diagnose(both, ".", "main.y", "", 0);
println("errors+warnings file: " + len(d1) as str);
foreach (d in d1) {
    println("  " + d.kind as str + " " + d.line as str + ":" + d.col as str + " " + d.msg);
}

// ── several errors at once: the checker reports all of them ─────────────
let many = "def f() -> long {\n    let a: str = 1;\n    let b: str = 2;\n    let c: bool = 3;\n    0\n}\n";
let d2 = diag.diagnose(many, ".", "main.y", "", 0);
println("several errors: " + len(d2) as str);

// ── every parser error family, all reported ─────────────────────────────
let syn = "def f( {\nlet = ;\n}\n";
let d3 = diag.diagnose(syn, ".", "main.y", "", 0);
println("syntactic: " + len(d3) as str);
foreach (d in d3) {
    println("  " + d.line as str + ":" + d.col as str + " " + d.msg);
}

// ── warnings only ───────────────────────────────────────────────────────
let warn = "def f() -> long {\n    let unused = 1;\n    2\n}\n";
let d4 = diag.diagnose(warn, ".", "main.y", "", 0);
println("warnings only: " + len(d4) as str);
foreach (d in d4) {
    println("  " + d.kind as str + " " + d.line as str + ":" + d.col as str + " " + d.msg);
}

// ── wlevel 1 turns on the optional checks ───────────────────────────────
let dropped = "def g() -> long { 1 }\ndef f() -> long {\n    g();\n    2\n}\n";
let d5 = diag.diagnose(dropped, ".", "main.y", "", 0);
let d6 = diag.diagnose(dropped, ".", "main.y", "", 1);
println("wlevel 0: " + len(d5) as str + "   wlevel 1: " + len(d6) as str);

// ── an unterminated literal: a diagnostic, not a dead server ────────────
let unterm = "let s = \"oops\nlet t = 1;\n";
let d7 = diag.diagnose(unterm, ".", "main.y", "", 0);
println("unterminated string: " + len(d7) as str);
foreach (d in d7) {
    println("  " + d.kind as str + " " + d.line as str + ":" + d.col as str + " " + d.msg);
}
println("still alive");

let uncomment = "/* never closed\nlet x = 1;\n";
let d8 = diag.diagnose(uncomment, ".", "main.y", "", 0);
println("unterminated comment: " + len(d8) as str);

// ── a diagnostic in an IMPORTED file is labelled with that file ─────────
let main = "import helper from \"./mod.y\";\nprint(helper.f());\n";
let d9 = diag.diagnose(main, HERE, "src/tools/lsp/test/main.y", "", 0);
println("with an import: " + len(d9) as str);
// The BUFFER'S OWN finding, with an import ahead of it in the splice. This is the
// case the user's editor showed worst: a diagnostic at the right place in the
// wrong coordinate system, so the editor could not draw it. `nosuchfn` is on line 3
// of a 3-line buffer whose import puts mod.y's 10 lines first -- spliced, that
// finding is on line 13, and it was published as 13.
let own = "import helper from \"./mod.y\";\nlet v = 1;\nlet w = nosuchfn(v);\n";
let d9b = diag.diagnose(own, HERE, "src/tools/lsp/test/main.y", "", 0);
println("the buffer's own finding: " + len(d9b) as str);
foreach (d in d9b) {
    println("  " + d.file + ":" + d.line as str + " " + d.msg);
};
// A Finding's `line` is 1-based and is the line IN THE FILE IT NAMES -- not the
// spliced line the checker reported, which for a file with imports is a different
// number entirely (mod.y's 8th line is the 10th of the splice). Both halves of
// that were wrong once: the line was the spliced one, and this expectation had
// the off-by-one baked in, so the pair agreed and the fixture passed on a wrong
// answer. mod.y's `let spare` really is on line 8.
foreach (d in d9) {
    println("  " + d.file + ":" + d.line as str + " " + d.msg);
}

// ── an import that does not exist ───────────────────────────────────────
// native_resolve_x handles this by printing to stdout and exit(1). In a server
// that is a dead request handler, so diag.check finds it first and answers with
// a diagnostic instead -- and answers ONLY with that, because with a file
// missing there is no program to check and everything else would be a cascade.
let gone = "import nope from \"./no_such_file.y\";\nlet a: str = 1;\nprint(a);\n";
let dgo = diag.diagnose(gone, HERE, HERE + "/main.y", "", 0);
println("missing import: " + len(dgo) as str);
foreach (d in dgo) {
    println("  " + d.line as str + ":" + d.col as str + " " + d.msg);
}
println("and it does not take the server down");

// An import that DOES exist still resolves, and the module's own warning is
// still found -- the pre-check must not stop the pipeline for a good import.
let okimp = diag.diagnose(main, HERE, HERE + "/main.y", "", 0);
println("good import still checks: " + len(okimp) as str + " (" + okimp[0].msg + ")");

// A by-name import (a std module) is never treated as missing, even though
// there is no such file next to the document.
let byname = diag.diagnose("import fs;\nprint(fs.exists(\".\"));\n", HERE, HERE + "/main.y", "", 0);
println("by-name import: " + len(byname) as str);
let bindings = diag.diagnose("import std.math as M;\nimport { gcd as common } from std.math;\nprint(M.isqrt(common(9, 18)));\n", HERE, HERE + "/main.y", "", 0);
println("aliased imports: " + len(bindings) as str);
let bad_selection = diag.diagnose("import { absent } from std.math;\n", HERE, HERE + "/main.y", "", 0);
foreach (f in bad_selection) { println(f.line as str + ":" + f.col as str + " " + f.msg); };

// The prelude resolves, then the same lifetime rule as ycc check applies.
let rd = "let l = readline();\nprint(is_some(l));\n";
let d10 = diag.diagnose(rd, ".", "main.y", "", 0);
println("readline lifetime: " + (len(d10) == 0) as str);

// ── an empty buffer is not an error ─────────────────────────────────────
println("empty: " + len(diag.diagnose("", ".", "main.y", "", 0)) as str);
println("blank: " + len(diag.diagnose("\n\n  \n", ".", "main.y", "", 0)) as str);

// ── an open overlay: the base is merged for the analysis ────────────────
// The document is x.linux.y; its base x.y supplies the type Conf and const N,
// so a clean answer proves the two were merged (neither name exists in the
// overlay text alone). The base and overlay on disk are in test/ov/.
let OV = HERE + "/ov";
let ov = "type Conf = { a: long, b: str };\n"
    + "def f() -> str {\n    let c: Conf = { a: 1, b: \"x\" };\n    if (c.a == 1) { \"ok\" } else { \"no\" }\n};\n"
    + "def g() -> long { 1 };\nexport { g };\n";
let dov = diag.diagnose(ov, OV, OV + "/x.linux.y", "", 0);
println("overlay merged: " + len(dov) as str);
foreach (d in dov) {
    println("  " + d.file + ":" + d.line as str + " " + d.msg);
}
// A diagnostic in the overlay text is labelled with the overlay file.
let ovbad = "def f() -> str { 1 };\n";
let dbad = diag.diagnose(ovbad, OV, OV + "/x.linux.y", "", 0);
println("overlay error: " + len(dbad) as str);
foreach (d in dbad) {
    println("  " + d.file + ":" + d.line as str + ":" + d.col as str + " " + d.msg);
}
// ── an unknown escape keeps its place when an edit reuses earlier tokens ─
let cache = diag.program_cache();
diag.program_tokens(cache, "let a = 1;\nlet b = \"\\q\"; let c = 2;\n");
let edited = "let a = 1;\nlet b = \"\\q\"; let c = \"\\w\" + f\"\\e{1}\n\\k\"; let d = \"\\z\";\n";
let reused = diag.program_tokens(cache, edited);
println("reused " + cache.reused as str + " tokens");
for t in reused { for e in t.esc ?? [] { println("  " + e.line as str + ":" + e.col as str + " " + e.text) } }
for d in diag.diagnose(edited, ".", "main.y", "", 0) { if d.msg.contains("escape") { println("  " + d.line as str + ":" + d.col as str + " " + d.msg) } }
