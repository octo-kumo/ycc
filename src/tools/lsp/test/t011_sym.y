// t011_sym.y -- the outline (documentSymbol).
//
// VS Code says "no symbols found in document" when this returns nothing, and
// the breadcrumb bar is built from it. It needs no compiler change, so there is
// nothing to be uncertain about except the shapes and the tree.
//
// The reference semantics this file pins, all of which are choices rather than
// deductions:
//   * a `def` is a Function whose range covers its BODY, and whose children are
//     the names directly inside it;
//   * a `let` inside a loop or an `if` is NOT a symbol -- an outline of every
//     assignment is a breadcrumb bar nobody reads;
//   * `type` is a Class-ish kind, `const` a Constant, an `import` a Module;
//   * `selectionRange` is the NAME, not the whole symbol, so "go to symbol"
//     lands on the identifier rather than on the closing brace.

import pos from "../../../y/lsp/pos.y";
import sym from "../../../y/lsp/sym.y";

const HERE = "src/tools/lsp/test";

// The shape of the tree as one line per symbol, so a diff shows exactly which
// entry moved.
def render(indent: str, xs: [SymEntry]) -> [str] {
    let out: [str] = [];
    foreach (x in xs) {
        out += indent + x.name + " k=" + x.kind as str + " " + x.line as str + ":" + x.ch as str + ".." + x.end_line as str + ":" + x.end_ch as str + " sel=" + x.sel_line as str + " d=[" + x.detail + "]";
        out += render(indent + "  ", x.children);
    }
    out
}

def show(label: str, src: str) -> long {
    println("== " + label + " ==");
    let lines = render("", sym.symbols(pos.doc_of(src)));
    foreach (l in lines) { println("  " + l); }
    len(lines)
}

def count(xs: [SymEntry]) -> long {
    let n = 0;
    foreach (x in xs) { n = n + 1 + count(x.children); }
    n
}

def all_names(xs: [SymEntry]) -> [str] {
    let out: [str] = [];
    foreach (x in xs) {
        out += x.name;
        out += all_names(x.children);
    }
    out
}

def count_names(xs: [str], want: str) -> long {
    let n = 0;
    foreach (x in xs) { if (x == want) { n = n + 1; } }
    n
}

def names_at(xs: [SymEntry], depth: long) -> [str] {
    let out: [str] = [];
    foreach (x in xs) {
        if (depth == 0) { out += x.name; }
        out += names_at(x.children, depth - 1);
    }
    out
}

// ── the kinds ───────────────────────────────────────────────────────────
println("SymbolKind: module=" + sym.K_MODULE as str + " function=" + sym.K_FUNCTION as str +
      " variable=" + sym.K_VARIABLE as str + " constant=" + sym.K_CONSTANT as str + " type=" + sym.K_TYPE as str);

// ── a whole module ──────────────────────────────────────────────────────
let prog = "import fs;\n\ntype Pair = { a: long, b: long };\n\nconst LIMIT = 10;\n\ndef outer(a: long) -> long {\n    let b = a + 1;\n    def inner(c: long) -> long {\n        let d = c * 2;\n        d\n    }\n    for i in 0..3 {\n        let tmp = i;\n        print(tmp);\n    }\n    inner(b) + LIMIT\n}\n\nprint(outer(1));\n";
show("module", prog);

// The loop-local `let tmp` must NOT be there, and `b` and `d` must be.
let tops = names_at(sym.symbols(pos.doc_of(prog)), 0);
let all = all_names(sym.symbols(pos.doc_of(prog)));
println("top level: " + join(tops, ", "));
println("every symbol: " + join(all, ", "));
println("the import is a symbol: " + (count_names(all, "fs") == 1) as str);
// The one that matters for an outline's usefulness: a `let` inside a `for` is
// not an entry. The first version of this check counted names at depth 0 only,
// where `tmp` could never appear anyway -- so it passed for the wrong reason.
println("no loop-local let: " + (count_names(all, "tmp") == 0) as str);
println("a let directly in a def body IS one: " + (count_names(all, "b") == 1) as str);
println("and one in a nested def too: " + (count_names(all, "d") == 1) as str);

// ── `def`'s range covers its body ────────────────────────────────────────
// This is what the outline draws, and what "reveal range" jumps to.
let one = "def f() -> long {\n    let x = 1;\n    x\n}\n";
let f = sym.symbols(pos.doc_of(one));
println("one def: " + (len(f) == 1) as str);
// The range ENDS at the closing brace's own position, so the brace is not
// included -- which is what an editor wants when it selects the symbol's extent.
println("  range " + f[0].line as str + ":" + f[0].ch as str + ".." + f[0].end_line as str + ":" + f[0].end_ch as str + " (want 0:4..3:0)");
println("  selectionRange is the name: " + (f[0].sel_line == 0 && f[0].sel_ch == 4) as str);
println("  the body let is a child: " + (len(f[0].children) == 1 && f[0].children[0].name == "x") as str);

// A one-line def: the range must not run past its own `}`.
let oneline = "def g() -> long { 1 }\nlet y = g();\n";
let gsyms = sym.symbols(pos.doc_of(oneline));
// `def g() -> long { 1 }` -- the `}` is at character 20, and the range ends there.
println("one-line def range: " + gsyms[0].line as str + ":" + gsyms[0].ch as str + ".." + gsyms[0].end_line as str + ":" + gsyms[0].end_ch as str + " (want 0:4..0:20)");

// A `def` with no body at all -- a forward declaration -- must still appear,
// and must NOT swallow what follows it.
let fwd = "def later() -> long;\nlet after = 1;\n";
let fsyms = sym.symbols(pos.doc_of(fwd));
println("a bodyless def appears: " + (len(fsyms) == 2 && fsyms[0].name == "later") as str);
println("and does not take the next one as a child: " + (len(fsyms[0].children) == 0) as str);

// ── nesting ─────────────────────────────────────────────────────────────
let deep = "def a() -> long {\n    def b() -> long {\n        def c() -> long {\n            0\n        }\n        c()\n    }\n    b()\n}\n";
let dsyms = sym.symbols(pos.doc_of(deep));
println("nested three deep: " + (len(dsyms) == 1 && len(dsyms[0].children) == 1 && len(dsyms[0].children[0].children) == 1) as str);
println("  innermost is c: " + (dsyms[0].children[0].children[0].name == "c") as str);

// ── the signature as `detail` ───────────────────────────────────────────
let sigs = sym.symbols(pos.doc_of("def h(x: long, y: str = \"a\") -> bool {\n    true\n}\n"));
println("detail: [" + sigs[0].detail + "]");
println("the default value's bracket does not truncate it: " + (index_of(sigs[0].detail, "y: str") >= 0) as str);

// ── a buffer that does not lex ──────────────────────────────────────────
// An unterminated string swallows the REST OF THE FILE: the tolerant scanner
// cannot know where the author meant it to end, so every `}` and every `def`
// after it is inside a string literal. That is not this module being weak, it is
// what a lexer does -- and it is why the highlighter still paints the file
// (R2.5) while the outline goes quiet below the error.
//
// So the assertion is the honest one: what is ABOVE the error is found, and
// nothing crashes.
let broken = "def ok() -> long {\n    let a = 1;\n    \"unterminated\n}\ndef after() -> long { 2 }\n";
let bnames = all_names(sym.symbols(pos.doc_of(broken)));
println("above the error, symbols are found: " + (count_names(bnames, "ok") == 1 && count_names(bnames, "a") == 1) as str);
println("below it the file is one string, so nothing else appears: " + (count_names(bnames, "after") == 0) as str);

// A closed string does not swallow anything, so the whole file is outlined.
let closed = "def ok() -> long {\n    let a = 1;\n    \"fine\"\n}\ndef after() -> long { 2 }\n";
let cnames = all_names(sym.symbols(pos.doc_of(closed)));
println("with the string closed, the later def is found too: " + (count_names(cnames, "after") == 1) as str);

// A stray `#` must not stop the pass.
let hash = "# not a comment in Y\ndef real() -> long { 1 }\n";
let hsyms = sym.symbols(pos.doc_of(hash));
println("a stray # does not stop the outline: " + (len(hsyms) == 1 && hsyms[0].name == "real") as str);

// ── degenerate inputs ───────────────────────────────────────────────────
println("empty: " + len(sym.symbols(pos.doc_of(""))) as str);
println("no defs: " + len(sym.symbols(pos.doc_of("let x = 1;\nprint(x);\n"))) as str);
println("only a def name, no body: " + len(sym.symbols(pos.doc_of("def\n"))) as str);
println("unclosed def: " + len(sym.symbols(pos.doc_of("def open() -> long {\n    let a = 1;\n"))) as str);

// ── and the real corpus: every file in src/y must yield symbols ─────────
// A file of compiler source with an empty outline would mean the pass is
// looking for something the language does not do.
import fs;
import io;
let files = (if let { value: _v } = (fs.list_dir("src/y")) { some(_v) } else { none })!;
let checked = 0;
let empty = 0;
let biggest = 0;
foreach (f in files) {
    if (f.ends_with(".y")) {
        let got = (if let { value: _v } = (fs.read_text("src/y/" + f)) { some(_v) } else { none });
        if is_some(got) {
            let s = sym.symbols(pos.doc_of(got!));
            checked = checked + 1;
            if (len(s) == 0) { empty = empty + 1; println("  EMPTY " + f); }
            if (count(s) > biggest) { biggest = count(s); }
        }
    }
}
// As in t010: the counts move whenever the compiler does, so the assertion is
// that every file yielded symbols and that one of them yielded a real outline.
println("src/y: every module has symbols: " + (empty == 0) as str);
// Keep a coverage threshold without pinning the changing module count.
println("the corpus was really read: " + (checked > 10 && biggest > 200) as str + " (a file yielded over 200 symbols)");
println("done");