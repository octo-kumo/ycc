// Meta declarations and shared module context use the compiler's own passes.
import io;
import diag from "../../../y/lsp/diag.y";
import scan from "../../../y/lsp/scan.y";
import xref from "../../../y/lsp/xref.y";
import fmt from "../../../y/lsp/fmt.y";

import test;
// No process.capture here: it starts a thread, and the compiler's regions,
// like the language server itself, need a program that has none.
let scratch = "";
match test.temp_dir("y-lsp-meta-") {
    { value: dir } => { scratch = dir; },
    { error: _ } => { exit(1); }
};
let meta_src = "#{\n    import schema from \"./schema.y\";\n    \"const ANSWER = \" + schema.VALUE as str + \"; print(ANSWER);\"\n}#\n";
fs.write_text(scratch + "/schema.y", "const VALUE = 42;\nexport { VALUE };\n");
println("delimiters scan cleanly: " + (len(scan.scan_full(meta_src).bad) == 0) as str);
println("formatter preserves meta source: " + (fmt.fmt(meta_src) == none) as str);
println("stray hash remains invalid: " + (len(scan.scan_full("let x = #;").bad) > 0) as str);
println("meta import and declaration: " + (len(diag.diagnose(meta_src, scratch, scratch + "/main.y", "", 0)) == 0) as str);
let broken = diag.diagnose("#{\n\"const X = 1;\"", scratch, scratch + "/main.y", "", 0);
println("unfinished block: " + (len(broken) == 1 && broken[0].msg.contains("unterminated #{ block") && broken[0].line == 1) as str);
let failed = diag.diagnose("#{ no_such_generator() }#", scratch, scratch + "/main.y", "", 0);
println("generator failure is a finding: " + (len(failed) == 1 && failed[0].msg.contains("undefined function 'no_such_generator'")) as str);
println("next check survives: " + (len(diag.diagnose("print(42);", scratch, scratch + "/main.y", "", 0)) == 0) as str);

fs.make_dir(scratch + "/modules");
fs.write_text(scratch + "/.ycontext", "entry.y\n");
fs.write_text(scratch + "/entry.y", "type Ambient = { n: long };\nconst BASE = 41;\nimport part from \"./modules/part.y\";\nprint(part.value({n: 1}));\n");
let mod_path = scratch + "/modules/part.y";
let mod_src = "// A module header.\ndef value(x: Ambient) -> long {\n    x.n + BASE\n};\n";
fs.write_text(mod_path, mod_src);
println("shared declarations: " + (len(diag.diagnose(mod_src, scratch + "/modules", mod_path, "", 0)) == 0) as str);
let edited = mod_src.replace("x.n + BASE", "x.n + \"bad\"");
let findings = diag.diagnose(edited, scratch + "/modules", mod_path, "", 0);
let own_error = false;
foreach (finding in findings) {
    if (finding.file == mod_path && finding.line == 2 && finding.msg.contains("str")) { own_error = true; };
};
println("unsaved edit uses module coordinates: " + own_error as str);
println("disk source untouched: " + ((if let { value: _v } = (fs.read_text(mod_path)) { some(_v) } else { none })! == mod_src) as str);
println("overlay cleared: " + (len(diag.diagnose(mod_src, scratch + "/modules", mod_path, "", 0)) == 0) as str);
let prepared = diag.xref_for(mod_src, scratch + "/modules", mod_path, "");
let mapped = false;
if (prepared != none) {
    let p = prepared!;
    let ln = xref.indexed_line(p.mine, 3);
    mapped = ln > 3 && expr_type(ln, 5).k != K.tunk;
};
println("module type index maps its own lines: " + mapped as str);
println("unrelated file checks independently: " + (len(diag.diagnose("print(1);", scratch, scratch + "/orphan.y", "", 0)) == 0) as str);
fs.remove_all(scratch);

foreach (compiler_file in ["src/y/asm.y", "src/y/array_lower.y"]) {
    let compiler_src = (if let { value: _v } = (fs.read_text(compiler_file)) { some(_v) } else { none })!;
    println(compiler_file + " diagnostics: " + len(diag.diagnose(compiler_src, "src/y", compiler_file, "", 0)) as str);
};
