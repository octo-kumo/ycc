// su_pkg.y -- packages: `ycc build` and `ycc vendor` (pkg.y; ycc.y
// build_project; native.y compile_package and the package objects).
//
// A project is a directory with a y.toml; `ycc build` compiles each package it
// depends on once (DIR/build/obj keeps the objects) and links every [bin] into
// DIR/build. Checks: a diamond of path dependencies builds and runs, each
// package's top level once and dependencies first; names stay qualified;
// records, closures, optionals, defaults, string globals, recursive types and
// optional record fields cross the boundary, and a package's globals are
// read-only; a rebuild compiles nothing and gives the same bytes; a body change
// recompiles that package only, an interface change its importers too; a
// damaged object, or one another compiler wrote, is rebuilt; a fresh build
// gives the same bytes as a cached one, and the C copy the same as ycc; inside
// a package, std modules, relative imports, its src roots, argv and process work;
// -g reaches the packages; errors and warnings name their file;
// every manifest, graph and command-line error; git dependencies are fetched,
// pinned in y.lock, and vendored. Each numbered section is a case of its own.
import fs;
import path;
import yt;
import yc;

let D = "";

def ycc_bin() -> str { yc.abs_path(yt.env("YSELF", yc.YCC)) };

def mk(file: str, text: str) {
    fs.make_dirs(path.dirname(file));
    yt.write(file, text);
};

def append(path: str, text: str) { fs.append_text(path, text); };

def edit(path: str, from: str, to: str) { yt.write(path, yt.read(path).replace(from, to)); };

// s without its trailing newlines (what $(cat f) compares)
def chomp(s: str) -> str {
    let n = s.length;
    while (n > 0 && s[n - 1] == 10) { n -= 1; };
    s[0:n]
};

def last_line(s: str) -> str {
    let l = yt.lines(s);
    if (l.length == 0) { "" } else { l[l.length - 1] }
};

def in_dir(cc: str, dir: str, args: [str]) -> yt.Res {
    let c = yt.cmd([cc] + args);
    c.cwd = dir;
    c.merge = true;
    c.timeout = 120 * yt.SCALE;
    yt.run(c)
};

// `cc build args...` in dir
def yb(cc: str, dir: str, args: [str]) -> yt.Res { in_dir(cc, dir, ["build"] + args) };

def same_text(name: str, want: str, got: str) {
    yt.check(name, chomp(got) == want, "want: " + yt.clip(want, 300) + "  got: " + yt.clip(got, 300));
};

def runs(name: str, want: str, bin: str, args: [str]) {
    same_text(name, want, yc.run_bin(bin, args, "", 10).out);
};

// The output lines that are not "compiling ...".
def built_lines(s: str) -> str {
    let r: [str] = [];
    foreach (l in yt.lines(s)) {
        if (!l.starts_with("compiling ")) { r += l; };
    };
    join(r, "\n")
};

// A package object without its key (the compiler's own hash differs between
// ycc and the C copy; the rest must not).
def obj_body(path: str) -> [byte] {
    let b = yt.bytes_of(path);
    // The version line can grow. Skip exactly the length-prefixed key,
    // leaving the version, serialized fields, diagnostics and checksum.
    let start = 0;
    while start < b.length && b[start] != 10 { start++ }
    if start == b.length { return b }
    start++;
    let i = start;
    let size = 0;
    while i < b.length && b[i] >= 48 && b[i] <= 57 {
        size = size * 10 + b[i] - 48
        if size > b.length { return b }
        i++
    }
    if i == start || i >= b.length || b[i] != 58 || i + 1 + size > b.length { return b }
    b[:start] + b[i + 1 + size:]
};

// A fresh build by ycc and one by the C copy print the same and write the
// same programs and objects.
def agree(name: str, dir: str, args: [str]) {
    let save = yt.tmp_dir("agree");
    fs.remove_all(dir + "/build");
    let a = yb(ycc_bin(), dir, args);
    if (a.code != 0) {
        yt.fail("C copy agrees: " + name, "ycc: " + yt.clip(a.out, 300));
        return;
    };
    yt.sh("cp -R " + yt.q(dir + "/build/.") + " " + yt.q(save));
    fs.remove_all(dir + "/build");
    let b = yb(yc.CYCC, dir, args);
    if (b.code != 0) {
        yt.fail("C copy agrees: " + name, "cycc: " + yt.clip(b.out, 300));
        return;
    };
    let bad = if (a.out != b.out) { "messages differ;" } else { "" };
    foreach (f in yt.ls(save)) {
        if (fs.is_file(save + "/" + f) && !yt.same_file(save + "/" + f, dir + "/build/" + f)) { bad += " " + f + " differs;"; };
    };
    foreach (f in yt.files(save + "/obj", "", ".yo")) {
        let n = path.basename(f);
        if (obj_body(f) != obj_body(dir + "/build/obj/" + n)) { bad += " obj/" + n + " differs;"; };
    };
    fs.remove_all(save);
    yt.check("C copy agrees: " + name, bad == "", bad);
};

// `ycc CMD args...` in dir exits 1, its last line `want`, and the C copy says
// the same.
def fails_cmd(cmd: str, name: str, want: str, dir: str, args: [str]) {
    foreach (cc in [ycc_bin(), yc.CYCC]) {
        let r = in_dir(cc, dir, [cmd] + args);
        let lines = yt.lines(r.out);
        let tail3 = join(lines[if (lines.length > 3) { lines.length - 3 } else { 0 }:], "|");
        yt.check(name + " (" + path.basename(cc) + ")", r.code == 1 && last_line(r.out) == want,
            "exit " + r.code as str + ", want: " + want + "  got: " + tail3);
    };
};

def fails(name: str, want: str, dir: str, args: [str]) { fails_cmd("build", name, want, dir, args); };

// ── 1. a diamond: app -> a, b, c; a -> c; b -> c ─────────────────────────

let APP_OUT = "init c\ninit a\ninit b\nmain\n42\n3 1\nhello world/hello b\nhello 3\nsome 5\n8 4 6\n-3q\"x\ttrue122-1.500000-|1sfalse1212.5000009";

def diamond() {
    let p = D + "/p1";
    mk(p + "/c/y.toml", "[package]\nname = \"c\"\nlib = \"lib.y\"\n");
    mk(p + "/c/lib.y", "print(\"init c\\n\");\nlet greeting = \"hello\";\nlet count = 3;\ntype Pt = { x: long, y: long };\n"
        + "def mkpt(x: long, y: long) -> Pt { { x: x, y: y } };\ndef norm1(p: Pt) -> long { p.x + p.y };\n"
        + "def adder(n: long) -> (long) -> long { def(x: long) -> long { x + n } };\n"
        + "def greet(who: str = \"world\") -> str { greeting + \" \" + who };\n"
        + "def maybe(n: long) -> long? { if (n > 0) { some(n) } else { none } };\n"
        + "def shout(s: str) -> str { s.upper() };\ndef sq(x: long) -> long { x * x };\n"
        + "def dfl(a: long = -3, s: str = \"q\\\"x\\t\", b: bool = true, ch: byte = 'z', fl: float = -1.5, o?: long) -> str {\n"
        + "    let os = \"-\";\n    if (o != none) { os = unwrap(o) as str; 0; } else { 0; };\n"
        + "    a as str + s + b as str + ch as str + fl as str + os\n};\n");
    mk(p + "/a/y.toml", "[package]\nname = \"a\"\nlib = \"a.y\"   # a comment\n\n[dependencies]\nc = { path = \"../c\" }\n");
    mk(p + "/a/a.y", "import c;\nprint(\"init a\\n\");\nlet doubled = c.count * 2;\n"
        + "def twice(n: long) -> long { c.adder(n)(n) };\ndef pt() -> { x: long, y: long } { c.mkpt(1, 2) };\n");
    mk(p + "/b/y.toml", "[package]\nname = 'b'\nlib = \"b.y\"\n[dependencies]\nc = { path = \"../c/\" }\n");
    mk(p + "/b/b.y", "import c;\nprint(\"init b\\n\");\ndef hi() -> str { c.greet() + \"/\" + c.greet(\"b\") };\n");
    mk(p + "/app/y.toml", "# the app\n[package]\nname = \"app\"\nversion = \"0.1.0\"\n\n[bin]\napp = \"main.y\"\ntool = \"tool.y\"\n\n"
        + "[dependencies]\na = { path = \"../a\" }\nb = { path = \"../b\" }\nc = { path = \"../c\" }\n");
    mk(p + "/app/main.y", "import a;\nimport b;\nimport c;\nprint(\"main\\n\");\nprint(a.twice(21) as str + \"\\n\");\n"
        + "let p = a.pt();\nprint(c.norm1(p) as str + \" \" + p.x as str + \"\\n\");\nprint(b.hi() + \"\\n\");\n"
        + "print(c.greeting + \" \" + c.count as str + \"\\n\");\nlet m = c.maybe(5);\n"
        + "if (m != none) { print(\"some \" + unwrap(m) as str + \"\\n\"); } else { print(\"none\\n\"); };\n"
        + "def sq(x: long) -> long { x * x * x };\n"
        + "print(sq(2) as str + \" \" + c.sq(2) as str + \" \" + a.doubled as str + \"\\n\");\n"
        + "print(c.dfl() + \"|\" + c.dfl(1, \"s\", false, 'y', 2.5, 9) + \"\\n\");\n");
    mk(p + "/app/tool.y", "import c;\nprint(\"tool \" + c.shout(c.greet(\"t\")) + \"\\n\");\n");
    let app = p + "/app";
    let all = "compiling c\ncompiling a\ncompiling b\nbuilt build/app\nbuilt build/tool";
    let r = yb(ycc_bin(), app, []);
    if (r.code == 0) {
        same_text("build compiles each package once, dependencies first", all, r.out);
    } else {
        yt.fail("a diamond builds", yt.clip(r.out, 300));
    };
    runs("the program runs: each package's top level once, in order", APP_OUT, app + "/build/app", []);
    runs("a bin that needs only c links only c (and its std unit)", "init c\ntool HELLO T", app + "/build/tool", []);
    // 2. the object cache
    let app1 = yt.bytes_of(app + "/build/app");
    same_text("a rebuild compiles nothing", "built build/app\nbuilt build/tool", yb(ycc_bin(), app, []).out);
    yt.check("a rebuild gives the same bytes", yt.bytes_of(app + "/build/app") == app1, "");
    edit(p + "/c/lib.y", "{ x + n }", "{ n + x }");
    same_text("a body change recompiles that package only", "compiling c\nbuilt build/app\nbuilt build/tool",
        yb(ycc_bin(), app, []).out);
    append(p + "/c/lib.y", "def extra() -> long { 1 };\n");
    same_text("an interface change recompiles the importers too", all, yb(ycc_bin(), app, []).out);
    runs("and the program still runs", APP_OUT, app + "/build/app", []);
    let app2 = yt.bytes_of(app + "/build/app");
    let cyo = yt.bytes_of(app + "/build/obj/c.yo");
    fs.write(app + "/build/obj/c.yo", cyo[0:30]);
    yt.write(app + "/build/obj/a.yo", "garbage\n");
    same_text("a damaged object is rebuilt", "compiling c\ncompiling a\nbuilt build/app\nbuilt build/tool", yb(ycc_bin(), app, []).out);
    let object_text = yt.read(app + "/build/obj/c.yo");
    let version_end = object_text.index_of("\n") + 1;
    yt.write(app + "/build/obj/c.yo", object_text[:version_end] + "99999999999999999999999999999:" + object_text[version_end:]);
    same_text("an overflowing cache field length is a miss", "compiling c\nbuilt build/app\nbuilt build/tool",
        yb(ycc_bin(), app, []).out);
    // Cut right after a complete field (the key's), wherever that falls: the
    // reader once indexed the byte after it, and whether a fixed cut landed
    // there depended on the key's length.
    let ct = yt.read(app + "/build/obj/c.yo");
    let kf = ct.index_of("\n") + 1;
    let kc = ct.index_of(":", kf);
    yt.write(app + "/build/obj/c.yo", ct[:kc + 1 + yt.num(ct[kf:kc], 0)]);
    same_text("an object cut after a whole field is rebuilt", "compiling c\nbuilt build/app\nbuilt build/tool",
        yb(ycc_bin(), app, []).out);
    fs.remove_all(app + "/build");
    yb(ycc_bin(), app, []);
    yt.check("a fresh build gives the same bytes as a cached one", yt.bytes_of(app + "/build/app") == app2, "");
    // A byte flipped inside the object -- in a string constant, where the key
    // and the length both stay right -- once rode through the cache: the object
    // carries a checksum over its own bytes now.
    let yo = app + "/build/obj/c.yo";
    let ob = yt.bytes_of(yo);
    let off = from_bytes(ob).index_of("hello");
    if (off >= 0) {
        ob[off + 1] = 72;
        fs.write(yo, ob);
        same_text("a flipped byte inside an object is rebuilt", "compiling c\nbuilt build/app\nbuilt build/tool",
            yb(ycc_bin(), app, []).out);
        runs("and the program still prints what it should", APP_OUT, app + "/build/app", []);
    } else {
        yt.skip("a flipped byte inside an object is rebuilt", "no string constant in the object");
    };
    agree("the diamond", app, []);
    if (yc.CYCC == ycc_bin()) {
        yt.skip("an object another compiler wrote is rebuilt", "$CYCC is $YSELF");
    } else {
        same_text("an object another compiler wrote is rebuilt", all, yb(ycc_bin(), app, []).out);
    };
    // an object knows its files by the paths the build saw: from elsewhere they
    // are other paths, and the packages compile again
    let el = yt.tmp_dir("elsewhere");
    let e = in_dir(ycc_bin(), el, ["build", app]);
    same_text("build DIR: paths start at DIR", "built " + app + "/build/app\nbuilt " + app + "/build/tool", built_lines(e.out));
    // 3. what a bin may not do with a package
    mk(app + "/bad.y", "import c;\nc.count = 5;\nc.greeting += \"x\";\nc.count++;\nc.nope();\nc.greet(1, 2);\n");
    yt.write(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\nbad = \"bad.y\"\n[dependencies]\nc = { path = \"../c\" }\n");
    same_text("a package's globals are read-only, its names checked",
        "bad.y:2:1: error: cannot assign to constant 'c.count'\nbad.y:3:12: error: cannot assign to constant 'c.greeting' ('+=')\n"
        + "bad.y:4:8: error: cannot assign to constant 'c.count' ('++')\nbad.y:5:7: error: undefined function 'c.nope'\n"
        + "bad.y:6:8: error: 'c.greet' takes 1 args, got 2", built_lines(yb(ycc_bin(), app, []).out));
    let saved = yt.read(p + "/c/lib.y");
    append(p + "/c/lib.y", "def broken() -> long { \"s\" + 1 };\n");
    same_text("an error in a package names its file", "compiling c\n../c/lib.y:18:1: error: 'broken' body: expected long, got str",
        yb(ycc_bin(), app, []).out);
    yt.write(p + "/c/lib.y", saved);
};

// 3b. recursive types cross a package: an exported function's type names them
// (tcode spells a tref out once), and the bin's own structurally equal union is
// the same type, its records the same tags
def recursive() {
    let r = D + "/rec";
    mk(r + "/ast/y.toml", "[package]\nname = \"ast\"\nlib = \"lib.y\"\n");
    mk(r + "/ast/lib.y", "type Expr = Num | Add;\ntype Num = { n: long };\ntype Add = { l: Expr, r: Expr };\n"
        + "def num(n: long) -> Expr { { n: n } };\ndef add(l: Expr, r: Expr) -> Expr { { l: l, r: r } };\n"
        + "def ev(e: Expr) -> long {\n    match e { Num x => x.n, Add a => ev(a.l) + ev(a.r) }\n};\n");
    mk(r + "/app/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\nast = { path = \"../ast\" }\n");
    mk(r + "/app/main.y", "import ast;\ntype E = N | A;\ntype N = { n: long };\ntype A = { l: E, r: E };\n"
        + "def depth(e: E) -> long {\n    match e { N => 1, A a => 1 + depth(a.l) }\n};\n"
        + "let e = ast.add(ast.num(1), ast.add(ast.num(2), ast.num(3)));\n"
        + "print(ast.ev(e) as str + \" \" + depth(e) as str + \"\\n\");\n"
        + "let mine: E = { l: { n: 4 }, r: { n: 5 } };\nprint(ast.ev(mine) as str + \"\\n\");\n");
    let b = yb(ycc_bin(), r + "/app", []);
    yt.check("a package's recursive types build", b.code == 0, yt.clip(b.out, 300));
    runs("recursive types cross a package: one type, one tag", "6 2\n9", r + "/app/build/app", []);
    agree("recursive types", r + "/app", []);
};

// Operators travel with the types of their own package, whatever it exports by
// name; those another package adds need an import of that package.
def operators() {
    let r = D + "/operators";
    mk(r + "/lib/y.toml", "[package]\nname = \"lib\"\nlib = \"lib.y\"\n");
    mk(r + "/lib/lib.y", "type Vec = { x: long, y: long };\n"
        + "def vec(x: long, y: long) -> Vec { { x, y } }\n"
        + "def (a: Vec) + (b: Vec) { { x: a.x + b.x, y: a.y + b.y } }\n"
        + "def -(a: Vec) -> Vec { { x: -a.x, y: -a.y } }\n"
        + "def (a: Vec) < (b: Vec) { a.x < b.x }\n"
        + "export { Vec, vec };\n");
    mk(r + "/scale/y.toml", "[package]\nname = \"scale\"\nlib = \"scale.y\"\n[dependencies]\nlib = { path = \"../lib\" }\n");
    mk(r + "/scale/scale.y", "import lib;\ndef (a: lib.Vec) * (k: long) -> lib.Vec { lib.vec(a.x * k, a.y * k) }\ndef twice(a: lib.Vec) { a * 2 }\n");
    let app = r + "/app";
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\nlib = { path = \"../lib\" }\nscale = { path = \"../scale\" }\n");
    mk(app + "/main.y", "import lib;\nimport scale;\n"
        + "let a = lib.vec(1, 2);\nlet b = a + lib.vec(3, 4) + a;\n"
        + "println(b, -a, a < b, a >= b, b * 3, scale.twice(a));\nb += a; b *= 2; println(b);\n");
    let built = yb(ycc_bin(), app, []);
    yt.check("a package with operators builds", built.code == 0, yt.clip(built.out, 500));
    if built.code != 0 { return }
    runs("operators cross a package", "{x: 5, y: 8}{x: -1, y: -2}truefalse{x: 15, y: 24}{x: 2, y: 4}\n{x: 12, y: 20}", app + "/build/app", []);
    agree("operators", app, []);
    edit(app + "/main.y", "import scale;", "import { twice } from scale;");
    edit(app + "/main.y", ", scale.twice(a)", "");
    let refused = yb(ycc_bin(), app, []);
    yt.check("another package's operator needs its import", refused.code != 0 && refused.out.contains("'*' is not defined on lib.Vec and long"), yt.clip(refused.out, 500));
}

// 3c. optional record fields cross a package: an exported function's parameter
// type keeps them optional (tcode writes `name?`)
// Enum cases, their shared fields and defaults, and a case's one fixed value
// are the same on both sides of a package boundary.
def enum_cases() {
    let r = D + "/enums";
    mk(r + "/lib/y.toml", "[package]\nname = \"lib\"\nlib = \"lib.y\"\n");
    mk(r + "/lib/lib.y", "enum Level { Low, High }\n"
        + "enum Node(line: long, eid = -1, tag: str = \"a=b\") { Id { v: str }, Break, Neg { e: Node, w: float = 1.5 } }\n"
        + "def flip(l: Level) -> Level { l == Level.Low ? Level.High : Level.Low }\n"
        + "def make(line: long) -> Node { Node.Neg { line, e: Node.Id { line, v: \"m\", eid: 4 } } }\n"
        + "def cut(line: long) -> Node { Node.Break { line } }\n"
        + "def loud(l = Level.High, times: long = 2) -> str { l.name().repeat(times) }\n"
        + "def both() { (Level.Low, make(9)) }\n");
    let app = r + "/app";
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\nlib = { path = \"../lib\" }\n");
    mk(app + "/main.y", "import lib;\nimport json;\n"
        + "import { Level } from lib;\n"
        + "println(lib.flip(lib.Level.Low), \" \", lib.flip(Level.High) == Level.Low, \" \", [Level.Low] == [lib.flip(Level.High)]);\n"
        + "let seen: {Level => long} = {}; seen[Level.High] = 1; seen[lib.flip(Level.Low)] = 2; println(seen);\n"
        + "let n = lib.make(4);\n"
        + "if n is lib.Node.Neg { println(n.w, \" \", n.tag, \" \", n.eid, \" \", n.e is lib.Node.Id); }\n"
        + "println(lib.cut(3), lib.Node.Break { line: 7 });\n"
        + "match lib.cut(1) { lib.Node.Break => println(\"break\"), _ => println(\"other\") }\n"
        + "println(lib.loud(), lib.loud(Level.Low), lib.loud(times: 1), lib.Level.names, Level.cases, \"High\" to Level);\n"
        + "let (l, m) = lib.both();\n"
        + "match m { Neg { e: Id { v } } if l == Level.Low => println(v), _ => println(\"other\") }\n"
        + "println(json.stringify(m));\n"
        + "match json.decode<lib.Node>(json.encode(m)) { { value } => println(value.line, value.name()), { error } => println(error) }\n");
    let b = yb(ycc_bin(), app, []);
    yt.check("enum package builds", b.code == 0, yt.clip(b.out, 500));
    if (b.code != 0) { return; };
    let want = "High true true\n{High: 2}\n1.500000 a=b -1 true\nBreak {line: 3, eid: -1, tag: a=b}Break {line: 7, eid: -1, tag: a=b}\nbreak\nHighHighLowLowHigh[Low, High][Low, High]High\nm\n{\"Neg\":{\"line\":9,\"eid\":-1,\"tag\":\"a=b\",\"e\":{\"Id\":{\"line\":9,\"eid\":4,\"tag\":\"a=b\",\"v\":\"m\"}},\"w\":1.5}}\n9Neg";
    runs("enums cross a package", want, app + "/build/app", []);
    agree("enums", app, []);
    edit(r + "/lib/lib.y", "eid = -1", "eid = -2");
    let again = yb(ycc_bin(), app, []);
    yt.check("a changed default rebuilds", again.code == 0, yt.clip(again.out, 500));
    runs("a changed default", want.replace("eid: -1", "eid: -2").replace("b -1", "b -2").replace("\"eid\":-1", "\"eid\":-2"), app + "/build/app", []);
};

def optional_fields() {
    let o = D + "/optf";
    mk(o + "/http/y.toml", "[package]\nname = \"http\"\nlib = \"lib.y\"\n");
    mk(o + "/http/lib.y", "type Opts = { url: str, timeout?: long, tag?: str };\ndef get(path: str, opts?: Opts) -> str {\n"
        + "    if (is_some(opts)) {\n        let o = opts!;\n"
        + "        path + \" \" + o.url + \" \" + o.timeout as str + \" \" + o.tag as str\n    } else { path }\n};\n"
        + "def show(o: Opts) -> str { o.url + \" \" + o.timeout as str };\n");
    mk(o + "/app/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\nhttp = { path = \"../http\" }\n");
    mk(o + "/app/main.y", "import http;\nprint(http.get(\"a\") + \"\\n\");\nprint(http.get(\"b\", { url: \"u\", timeout: 5 }) + \"\\n\");\n"
        + "print(http.show({ url: \"v\" }) + \" | \" + http.show({ url: \"w\", timeout: none, tag: \"t\" }) + \"\\n\");\n");
    let b = yb(ycc_bin(), o + "/app", []);
    yt.check("a package's optional fields build", b.code == 0, yt.clip(b.out, 300));
    runs("optional record fields cross a package", "a\nb u 5 none\nv none | w none", o + "/app/build/app", []);
    agree("optional fields", o + "/app", []);
};

// Keep the library cached while changing only the client: a warm build
// must resolve names, receiver identity and conversions from the interface.
def public_names() {
    let r = D + "/public";
    mk(r + "/dims/y.toml", "[package]\nname = \"dims\"\nlib = \"lib.y\"\n");
    mk(r + "/dims/lib.y", "type Size = { n: long };\n"
        + "def make(n: long) -> Size { { n: n } }\n"
        + "def (s: Size) scaled(by: long = 2, plus: long = 0) -> long { s.n * by + plus }\n"
        + "def parse(text: str) -> Size? { if (text == \"x\") { some(make(5)) } else { none } }\n"
        + "convert str to Size = parse;\n");
    let app = r + "/app";
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\ndims = { path = \"../dims\" }\n");
    mk(app + "/main.y", "import dims as D;\nimport { Size as S, make as box } from dims;\n"
        + "let s = \"x\" to S;\nprintln(s!.scaled(plus: 3));\n"
        + "println(box(n: 4).scaled(plus: 1, by: 3));\nprintln(D.make(8).scaled());\n");
    let b = yb(ycc_bin(), app, []);
    yt.check("public names build", b.code == 0, yt.clip(b.out, 500));
    if (b.code != 0) { return; };
    runs("public names", "13\n13\n16", app + "/build/app", []);
    edit(app + "/main.y", "plus: 3", "plus: 4");
    let warm = yb(ycc_bin(), app, []);
    yt.check("cached public names build", warm.code == 0, yt.clip(warm.out, 500));
    runs("cached public names", "14\n13\n16", app + "/build/app", []);
    agree("public names", app, []);
};

def selected_names() {
    let r = D + "/selected";
    mk(r + "/data/y.toml", "[package]\nname = \"data\"\nlib = \"lib.y\"\n");
    mk(r + "/data/lib.y", "println(\"init\");\ntype Item = { n: long };\nlet count = 3;\n"
        + "const LIMIT = 10;\ndef private() -> long { 5 };\n"
        + "def make(n: long = 7) -> Item { { n: n } };\nexport { Item, count, LIMIT, make };\n");
    let app = r + "/app";
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\ndata = { path = \"../data\" }\n");
    mk(app + "/main.y", "import data as D;\nimport { Item as I, count as n, LIMIT, make } from data;\n"
        + "let it: I = make();\nprintln(it.n + n + LIMIT + D.count);\n");
    let b = yb(ycc_bin(), app, []);
    yt.check("selected package exports", b.code == 0, yt.clip(b.out, 500));
    if (b.code != 0) { return; };
    runs("selected package initialized once", "init\n23", app + "/build/app", []);
    edit(app + "/main.y", "count as n", "LIMIT as n");
    let warm = yb(ycc_bin(), app, []);
    yt.check("changed selection builds", warm.code == 0, yt.clip(warm.out, 500));
    runs("selection participates in cache key", "init\n30", app + "/build/app", []);
    mk(app + "/main.y", "import { private } from data;\n");
    let hidden = yb(ycc_bin(), app, []);
    yt.check("private package name", hidden.code != 0 && hidden.out.contains("module does not export 'private'"), hidden.out);
    mk(app + "/main.y", "import { count as n } from data;\nn = 42;\n");
    let write = yb(ycc_bin(), app, []);
    yt.check("package alias remains read-only", write.code != 0 && write.out.contains("cannot assign to constant 'data.count'"), write.out);
};

// ── 4. inside a package: std, relative and root imports; argv, process ──
def inside() {
    let q = D + "/p2";
    mk(q + "/u/y.toml", "[package]\nname = \"u\"\nlib = \"src/u.y\"\nsrc = [\"src\", \"more\"]\ndescription = \"utilities\"\n");
    mk(q + "/u/src/u.y", "import struct;\nimport process;\nimport helper from \"./helper.y\";\nimport extra;\n"
        + "def first_arg() -> str { let a = argv(); if (len(a) > 1) { a[1] } else { \"none\" } };\n"
        + "def run(cmd: str) -> void { region { process.run(process.shell(cmd)); } };\ndef h() -> long { helper.hval() + extra.xval() };\n"
        + "def packed() -> long { len(struct.u32be(7)) };\n");
    mk(q + "/u/src/helper.y", "def hval() -> long { 40 };\n");
    mk(q + "/u/more/extra.y", "def xval() -> long { 2 };\n");
    mk(q + "/app/y.toml", "[package]\nname = \"app\"\nlib = \"lib/app.y\"\n[bin]\napp = \"main.y\"\n[dependencies]\nu = { path = \"../u\" }\n");
    mk(q + "/app/lib/app.y", "import u;\ndef total() -> long { u.h() + 1 };\n");
    mk(q + "/app/main.y", "import u;\nimport app;\n"
        + "print(u.first_arg() + \" \" + u.h() as str + \" \" + app.total() as str + \" \" + u.packed() as str + \"\\n\");\n"
        + "u.run(\"echo ran\");\n");
    let app = q + "/app";
    let b = yb(ycc_bin(), app, []);
    if (b.code == 0) {
        same_text("a project's own lib is a package too", "compiling u\ncompiling app\nbuilt build/app", b.out);
    } else {
        yt.fail("a project with imports inside its packages builds", yt.clip(b.out, 300));
    };
    runs("std, relative and root imports, argv and process inside a package", "xyz 42 43 4\nran", app + "/build/app", ["xyz"]);
    agree("imports inside packages", app, []);
    agree("imports inside packages, -g", app, ["-g"]);
    if (yt.have("addr2line") && yt.have("nm")) {
        let a = "";
        foreach (l in yt.exe(["nm", app + "/build/app"]).out.split("\n")) {
            let w = yt.words(l);
            if (w.length == 3 && w[2] == "hval") { a = w[0]; };
        };
        let loc = chomp(yt.exe(["addr2line", "-e", app + "/build/app", "0x" + a]).out);
        yt.check("-g: a package's code maps to its file (" + loc + ")", loc.ends_with("/u/src/helper.y:1"),
            "hval at 0x" + a + ": " + loc);
    } else {
        yt.skip("-g: a package's code maps to its file", "no addr2line");
    };
    // warnings: a package and bin on every build, naming its file; --warnings=none drops them
    append(q + "/u/src/helper.y", "def warned() -> long { let w = 1; 2 };\n");
    append(app + "/main.y", "def main_w() -> long { let z = 3; 0 };\n");
    same_text("warnings name their files, and the build goes on",
        "compiling u\n../u/src/helper.y:2:24: warning: unused variable 'w'\ncompiling app\nmain.y:5:24: warning: unused variable 'z'\nbuilt build/app",
        yb(ycc_bin(), app, []).out);
    same_text("a warm object replays package warnings in order",
        "../u/src/helper.y:2:24: warning: unused variable 'w'\nmain.y:5:24: warning: unused variable 'z'\nbuilt build/app", yb(ycc_bin(), app, []).out);
    fs.remove_all(app + "/build");
    same_text("-w drops the warnings", "compiling u\ncompiling app\nbuilt build/app", yb(ycc_bin(), app, ["--warnings=none"]).out);
    agree("warnings", app, []);
};

// ── 4a. ycc check: manifest, packages and bins, no build artifacts ──────
def project_check() {
    let cc = ycc_bin();
    let r = D + "/chk";
    let lib = r + "/lib";
    let app = r + "/app";
    let libsrc = "export { Vec, vec, total, label, count };\n"
        + "type Vec = { x: long, y: long };\n"
        + "def vec(x: long, y: long) -> Vec { { x, y } };\n"
        + "def (a: Vec) + (b: Vec) -> Vec { { x: a.x + b.x, y: a.y + b.y } };\n"
        + "def total(v: Vec, bias = 1) -> long { v.x + v.y + bias };\n"
        + "def label() -> str { \"v\" };\nlet count = 2;\n";
    let mainsrc = "import lib;\nlet v = lib.vec(1, 2) + lib.vec(3, 4);\n"
        + "let n = lib.total(v, bias: 5) + lib.count;\nprintln(n, \" \", lib.label());\n";
    mk(lib + "/y.toml", "[package]\nname = \"lib\"\nlib = \"lib.y\"\n");
    mk(lib + "/lib.y", libsrc);
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\nlib = { path = \"../lib\" }\n");
    mk(app + "/main.y", mainsrc);
    let ok = in_dir(cc, app, ["check"]);
    yt.check("check a project without building", ok.code == 0 && !fs.exists(app + "/build") &&
        !ok.out.contains("error"), yt.clip(ok.out, 500));
    let explicit = in_dir(cc, r, ["check", "app"]);
    yt.check("check accepts a project directory", explicit.code == 0 && !fs.exists(app + "/build"),
        yt.clip(explicit.out, 500));
    // a stale object is neither trusted nor rewritten
    mk(app + "/build/obj/app.yo", "garbage\n");
    let stale = in_dir(cc, app, ["check"]);
    yt.check("check ignores and leaves build objects alone", stale.code == 0 &&
        yt.read(app + "/build/obj/app.yo") == "garbage\n" && !fs.exists(app + "/build/obj/lib.yo"),
        yt.clip(stale.out, 500));
    fs.remove_all(app + "/build");

    mk(lib + "/lib.y", libsrc + "def broken() -> long { \"s\" + 1 };\n");
    let le = in_dir(cc, app, ["check"]);
    yt.check("check reports a package error", le.code == 1 && le.out.contains("lib.y:") &&
        le.out.contains("'broken' body: expected long, got str") && !fs.exists(app + "/build"), yt.clip(le.out, 500));
    mk(lib + "/lib.y", libsrc);

    mk(app + "/main.y", mainsrc + "let bad: long = lib.label();\n");
    let be = in_dir(cc, app, ["check"]);
    yt.check("check reports a bin error against a package", be.code == 1 && be.out.contains("main.y:") &&
        be.out.contains("expected long, got str") && !fs.exists(app + "/build"), yt.clip(be.out, 500));
    mk(app + "/main.y", mainsrc);

    mk(lib + "/lib.y", libsrc + "def warned() -> long { let w = 1; 2 };\n");
    mk(app + "/main.y", mainsrc + "def main_w() -> long { let z = 3; 0 };\n");
    let warn = in_dir(cc, app, ["check"]);
    yt.check("check reports package and bin warnings", warn.code == 0 &&
        warn.out.contains("lib.y:") && warn.out.contains("unused variable 'w'") &&
        warn.out.contains("main.y:") && warn.out.contains("unused variable 'z'"), yt.clip(warn.out, 800));
    let quietw = in_dir(cc, app, ["check", "--warnings=none"]);
    yt.check("check warnings=none", quietw.code == 0 && !quietw.out.contains("unused variable"), yt.clip(quietw.out, 300));
    mk(lib + "/lib.y", libsrc);
    mk(app + "/main.y", mainsrc);

    mk(lib + "/lib.y", "export { work };\ndef start() -> long { let t = spawn { 1 }; join t }\ndef work() -> long { start() }\n");
    mk(app + "/main.y", "import lib;\ndef main() -> long { lib.work() }\nexit(main());\n");
    let life = in_dir(cc, app, ["check", "--gc=never"]);
    yt.check("check exports lifetime summaries across packages", life.code == 1 &&
        life.out.contains("main → lib.work → start → spawn") && life.out.contains("lib.y:2:"), yt.clip(life.out, 800));
    mk(lib + "/lib.y", libsrc);
    mk(app + "/main.y", mainsrc);

    let y = D + "/chky";
    foreach (n in ["aa", "bb"]) {
        mk(y + "/" + n + "/y.toml", "[package]\nname = \"" + n + "\"\nlib = \"" + n + ".y\"\n");
        mk(y + "/" + n + "/" + n + ".y", "export { who };\ndef who() -> long { 1 };\ndef y_who() -> long { 2 };\n");
    };
    mk(y + "/app/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\naa = { path = \"../aa\" }\nbb = { path = \"../bb\" }\n");
    mk(y + "/app/main.y", "import aa;\nimport bb;\nprintln(aa.who() + bb.who());\n");
    let dup = in_dir(cc, y + "/app", ["check"]);
    yt.check("check catches duplicate y_ names", dup.code == 1 && dup.out.contains("duplicate y_ name 'y_who'") &&
        dup.out.contains("'aa'") && dup.out.contains("'bb'"), yt.clip(dup.out, 500));

    let bad = yt.tmp_dir("chkm");
    yt.write(bad + "/y.toml", "[nope]\n");
    let bm = in_dir(cc, bad, ["check"]);
    yt.check("check validates y.toml", bm.code == 1 && bm.out.contains("error: y.toml:1: unknown table [nope]"),
        yt.clip(bm.out, 300));
};

// ── 4b. a wide level: its packages compile in parallel ──────────────────
// One wide level exercises the wave cap (BUILD_JOBS), the child mode a wave
// spawns (`ycc build --one`), and the object a dispatched package's warnings
// ride back in -- none of which the bytes may depend on.
def wide() {
    let w = D + "/wide";
    mk(w + "/p0/y.toml", "[package]\nname = \"p0\"\nlib = \"lib.y\"\n");
    mk(w + "/p0/lib.y", "let base = 1;\ndef b0(a: long) -> long { a + base };\ndef w0() -> long { b0(0) };\n");
    let toml = "[package]\nname = \"app\"\n\n[bin]\napp = \"main.y\"\n\n[dependencies]\np0 = { path = \"../p0\" }\n";
    let main = "import p0;\n";
    let sum = "p0.w0()";
    for i in 1..6 {
        let n = "p" + i as str;
        let k = i as str;
        mk(w + "/" + n + "/y.toml", "[package]\nname = \"" + n + "\"\nlib = \"lib.y\"\n\n[dependencies]\np0 = { path = \"../p0\" }\n");
        mk(w + "/" + n + "/lib.y", "import p0;\ndef v" + k + "(a: long) -> long { let x = a + " + k + "; x * 2 };\n"
            + "def w" + k + "() -> long { v" + k + "(" + k + ") + p0.b0(0) };\n");
        toml += n + " = { path = \"../" + n + "\" }\n";
        main += "import " + n + ";\n";
        sum += " + " + n + ".w" + k + "()";
    };
    mk(w + "/app/y.toml", toml);
    mk(w + "/app/main.y", main + "print((" + sum + ") as str + \"\\n\");\n");
    let app = w + "/app";
    let all = "compiling p0\ncompiling p1\ncompiling p2\ncompiling p3\ncompiling p4\ncompiling p5\nbuilt build/app";
    same_text("a wide level compiles, in waves of four", all, yb(ycc_bin(), app, []).out);
    // w0() is 0 + base = 1, and wi() is (i + i) * 2 + b0(0) = 4i + 1
    runs("and the program is right", "66", app + "/build/app", []);
    same_text("its rebuild spawns nothing", "built build/app", yb(ycc_bin(), app, []).out);
    fs.remove_file(app + "/build/obj/p3.yo");
    same_text("ycc build --one compiles one package and says nothing", "", yb(ycc_bin(), app, ["--one", "p3"]).out);
    same_text("and the object it wrote is current", "built build/app", yb(ycc_bin(), app, []).out);
    fails("ycc build --one with no such package", "error: no package 'zz' in .", app, ["--one", "zz"]);
    // a dispatched package's warnings come back in the object and print where
    // the serial loop would have printed them: in package order, once
    append(w + "/p2/lib.y", "def extra2() -> long { let w = 9; 2 };\n");
    fs.remove_all(app + "/build");
    let six = "compiling p0\ncompiling p1\ncompiling p2\ncompiling p3\ncompiling p4\ncompiling p5\n";
    same_text("a dispatched package's warnings print in package order",
        six + "../p2/lib.y:4:24: warning: unused variable 'w'\nbuilt build/app", yb(ycc_bin(), app, []).out);
    fs.remove_all(app + "/build");
    same_text("-w reaches the children too", all, yb(ycc_bin(), app, ["--warnings=none"]).out);
    // --std=source has no pack, so the level goes out to nobody and the loop does
    // it, one package at a time
    fs.remove_all(app + "/build");
    same_text("--std=source builds the level in one process",
        "compiling p0\ncompiling p1\ncompiling p2\n../p2/lib.y:4:24: warning: unused variable 'w'\ncompiling p3\ncompiling p4\ncompiling p5\nbuilt build/app",
        yb(ycc_bin(), app, ["--std=source"]).out);
    runs("and the program is still right", "66", app + "/build/app", []);
    agree("a wide level", app, []);
    fails("ycc build --one with no name", "ycc: --one needs a package name", app, ["--one"]);
    // the child's own failures: before its dependencies are objects, and with a
    // dependency's object another compiler wrote
    fs.remove_all(app + "/build");
    fails("ycc build --one before its dependency", "error: package 'p0' was not compiled first", app, ["--one", "p3"]);
    yb(ycc_bin(), app, []);
    if (yc.CYCC == ycc_bin()) {
        yt.skip("ycc build --one with a dependency's foreign object", "$CYCC is $YSELF");
    } else {
        same_text("ycc build --one with a dependency's foreign object", "error: package 'p0' has no current object",
            yb(yc.CYCC, app, ["--one", "p3"]).out);
    };
};

// ── 5. errors: the manifest ──────────────────────────────────────────────
let MANIFESTS = [
    ["unclosed table header", "error: y.toml:1: expected ']' after the table name", "[package"],
    ["an array of tables", "error: y.toml:1: [[package]] has no place in a manifest", "[[package]]"],
    ["a bad table name", "error: y.toml:1: bad table name 'pack age'", "[pack age]"],
    ["a table twice", "error: y.toml:2: table [package] appears twice", "[package]\n[package]"],
    ["a line that is no key = value", "error: y.toml:2: expected 'key = value'", "[package]\nname"],
    ["a bad key", "error: y.toml:2: bad key 'na me'", "[package]\nna me = \"x\""],
    ["a key twice", "error: y.toml:3: duplicate key 'name'", "[package]\nname = \"a\"\nname = \"b\""],
    ["a bare value", "error: y.toml:2: expected a string, an array or an inline table after '='", "[package]\nname = x"],
    ["text after the value", "error: y.toml:2: unexpected text after the value", "[package]\nname = \"a\" b"],
    ["an unterminated string", "error: y.toml:2: unterminated string", "[package]\nname = \"a"],
    ["an unknown escape", "error: y.toml:2: unknown escape '\\q' in a string", "[package]\nname = \"a\\q\""],
    ["an array without a comma", "error: y.toml:2: expected ',' or ']' in an array", "[package]\nsrc = [\"a\" \"b\"]"],
    ["an array of numbers", "error: y.toml:2: expected a string", "[package]\nsrc = [1]"],
    ["an inline table without a key", "error: y.toml:2: expected a key", "[dependencies]\nx = { = \"a\" }"],
    ["an inline table without '='", "error: y.toml:2: expected '=' after 'path'", "[dependencies]\nx = { path \"a\" }"],
    ["an inline table's key twice", "error: y.toml:2: duplicate key 'path'", "[dependencies]\nx = { path = \"a\", path = \"b\" }"],
    ["an inline table without a comma", "error: y.toml:2: expected ',' or '}' in an inline table",
     "[dependencies]\nx = { path = \"a\" git = \"b\" }"],
    ["an unknown table", "error: y.toml:1: unknown table [nope]", "[nope]"],
    ["personal settings", "error: y.toml:1: [output] is personal; use ycc config -u instead", "[output]"],
    ["an unknown build key", "error: y.toml:2: unknown key 'color' in [build]", "[build]\ncolor = \"auto\""],
    ["invalid build optimization", "error: y.toml:2: optimize must be one of: speed, size", "[build]\noptimize = \"fast\""],
    ["empty target set", "error: y.toml:2: target must not be empty", "[build]\ntarget = []"],
    ["duplicate architecture", "error: y.toml:2: duplicate arch 'x64'", "[build]\narch = ['x64', 'x64']"],
    ["invalid target in set", "error: y.toml:2: target must be one of: host, linux, win, web, kernel, macos",
     "[build]\ntarget = ['linux', 'winn']"],
    ["no compatible platform", "error: y.toml: incompatible build target web,win and architecture aarch64",
     "[package]\nname = 'a'\n[build]\ntarget = ['web', 'win']\narch = ['aarch64']"],
    ["non-platform array", "error: y.toml:2: 'optimize' must be a string", "[build]\noptimize = ['size']"],
    ["incompatible build architecture", "error: y.toml: incompatible build target web and architecture x64",
     "[package]\nname = \"a\"\n[build]\ntarget = \"web\"\narch = \"x64\""],
    ["unsupported debug symbols", "error: y.toml: debug is unavailable for macos",
     "[package]\nname = \"a\"\n[build]\ntarget = \"macos\"\ndebug = \"true\""],
    ["a key outside any table", "error: y.toml:1: 'name' is outside any table", "name = \"x\""],
    ["a name that is no string", "error: y.toml:2: 'name' must be a string", "[package]\nname = [\"a\"]"],
    ["no name", "error: y.toml: [package] has no name", "[package]\nlib = \"l.y\""],
    ["a name that is no identifier", "error: y.toml:2: package name 'my-app' is not an identifier", "[package]\nname = \"my-app\""],
    ["a name that is a keyword", "error: y.toml:2: package name 'while' is a keyword", "[package]\nname = \"while\""],
    ["src that is no array", "error: y.toml:3: 'src' must be an array of strings", "[package]\nname = \"a\"\nsrc = \"src\""],
    ["an unknown [package] key", "error: y.toml:3: unknown key 'edition' in [package]", "[package]\nname = \"a\"\nedition = \"1\""],
    ["a subsystem that is neither", "error: y.toml:3: subsystem must be \"console\" or \"gui\", got 'windows'", "[package]\nname = \"a\"\nsubsystem = \"windows\""],
    ["a bin named obj", "error: y.toml:4: 'obj' cannot name a bin: build/obj is ycc's own", "[package]\nname = \"a\"\n[bin]\nobj = \"m.y\""],
    ["a dependency name that is no identifier", "error: y.toml:4: dependency name 'my-dep' is not an identifier",
     "[package]\nname = \"a\"\n[dependencies]\nmy-dep = { path = \"x\" }"],
    ["a dependency name that is a keyword", "error: y.toml:4: dependency name 'let' is a keyword",
     "[package]\nname = \"a\"\n[dependencies]\nlet = { path = \"x\" }"],
    ["an unknown dependency key", "error: y.toml:2: unknown key 'tag' in dependency 'x'", "[dependencies]\nx = { path = \"a\", tag = \"b\" }"],
    ["a version requirement", "error: y.toml:2: dependency 'x' must be { path = \"...\" } or { git = \"...\", rev = \"...\" }",
     "[dependencies]\nx = \"1.0\""],
    ["a path and a git", "error: y.toml:2: dependency 'x' has both a path and a git", "[dependencies]\nx = { path = \"a\", git = \"b\" }"],
    ["a rev without a git", "error: y.toml:2: dependency 'x' has a rev but no git", "[dependencies]\nx = { path = \"a\", rev = \"b\" }"],
    ["nothing to build", "error: y.toml has no [bin] and no lib: nothing to build", "[package]\nname = \"a\""],
    ["a missing bin", "error: cannot read file 'nope.y'", "[package]\nname = \"a\"\n[bin]\nx = \"nope.y\""],
];

def manifests() {
    let m = yt.tmp_dir("m");
    fails("no manifest", "error: cannot read 'y.toml'", m, []);
    foreach (t in MANIFESTS) {
        yt.write(m + "/y.toml", t[2] + "\n");
        fails(t[0], t[1], m, []);
    };
    fails("an unknown flag", "ycc: unknown flag '--bogus' (see ycc -h)", m, ["--bogus"]);
    fails("two directories", "error: ycc build takes one project directory", m, ["a", "b"]);
    fails_cmd("vendor", "vendor: two directories", "error: ycc vendor takes one project directory", m, ["a", "b"]);
    yt.write(m + "/y.toml", "[nope]\n");
    fails_cmd("vendor", "vendor: a broken manifest", "error: y.toml:1: unknown table [nope]", m, []);
};

// ── 5b. a Windows build: build/win/NAME.exe, and its subsystem ────────
// `ycc build --target=win` keeps its objects and its image apart from the Linux ones; the
// manifest's `subsystem = "gui"` makes a GUI image, and the C copy builds the same bytes.
// A PE header's Subsystem word is at the optional header's
// offset 68; the PE header's offset is the dword at 0x3c.
def subsystem_of(path: str) -> long {
    let b = yt.bytes_of(path);
    if (b.length < 0x100) { return -1; };
    let pe = yt.le(b, 0x3c, 4);
    yt.le(b, pe + 24 + 68, 2)
};

def windows_build() {
    let p = D + "/win";
    mk(p + "/y.toml", "[package]\nname = \"w\"\nsubsystem = \"gui\"\n[bin]\nw = \"main.y\"\n");
    mk(p + "/main.y", "print(\"hi\\n\");\n");
    let exe = p + "/build/win/w.exe";
    let a = yb(ycc_bin(), p, ["--target=win"]);
    yt.check("a Windows build", a.code == 0 && fs.is_file(exe) && !fs.is_file(p + "/build/w"), yt.clip(a.out, 300));
    yt.check("the manifest's subsystem makes a GUI image", subsystem_of(exe) == 2, "subsystem " + subsystem_of(exe) as str);
    let keep = yt.tmp("gui.exe");
    yt.sh("cp " + yt.q(exe) + " " + yt.q(keep));
    fs.remove_all(p + "/build");
    let c = yb(yc.CYCC, p, ["--target=win"]);
    yt.check("the C copy builds the same GUI image", c.code == 0 && yt.same_file(keep, exe), yt.clip(c.out, 300));
    fs.remove_all(p + "/build");
    let l = yb(ycc_bin(), p, []);
    yt.check("a Linux build is not a Windows one", l.code == 0 && fs.is_file(p + "/build/w") && !fs.is_file(p + "/build/win/w.exe"), yt.clip(l.out, 300));
};

def platform_sets() -> void {
    let p = D + "/platforms";
    let cc = ycc_bin();
    let manifest = p + "/y.toml";
    let base = "[package]\nname = 'demo'\n[bin]\ndemo = 'main.y'\n[build]\n";
    mk(manifest, base + "target = ['linux', 'win'] # platforms\narch = ['x64', 'aarch64']\n");
    mk(p + "/main.y", "println(target.os, \"/\", target.arch)\n");
    let checked = in_dir(cc, p, ["check"]);
    yt.check("check platform set without build artifacts", checked.code == 0 && !fs.exists(p + "/build"), checked.out);
    fails("package worker needs an exact platform", "error: --one needs a single target and architecture in [build]",
        p, ["--one", "demo"]);
    let seed = in_dir(yc.CYCC, p, ["check"]);
    yt.check("C seed dispatches the same platform set", seed.code == 0 && !fs.exists(p + "/build"), seed.out);
    let built = yb(cc, p, []);
    let dir = p + "/build/";
    let native = dir + "linux-x64/demo";
    let arm = dir + "linux-aarch64/demo";
    let win = dir + "win-x64/demo.exe";
    yt.check("build every compatible pair in separate directories", built.code == 0 &&
        fs.is_file(native) && fs.is_file(arm) && fs.is_file(win) && !fs.exists(dir + "win-aarch64")
        && built.out.contains("skipping incompatible build target win and architecture aarch64"), built.out);
    if built.code != 0 { return; }
    let a = yt.bytes_of(arm);
    yt.check("separate ELF and PE architectures", len(a) > 20 && yt.le(a, 18, 2) == 183 &&
        subsystem_of(win) == 3, built.out);
    runs("host output from platform set", "linux/x64", native, []);
    let run = in_dir(cc, p, ["run"]);
    yt.check("run uses the host platform from the set", run.code == 0 &&
        run.out.contains("linux/x64") && !fs.exists(dir + "demo"), run.out);
    let again = yb(cc, p, ["--build-plan"]);
    yt.check("independent warm platform images", again.code == 0 && again.out.count("image hit") >= 2, again.out);
    let clean = in_dir(cc, p, ["clean"]);
    yt.check("clean removes platform caches but leaves binaries", clean.code == 0 && fs.is_file(native) &&
        fs.is_file(arm) && fs.is_file(win) && !len(yt.files(dir, "", ".yi")), clean.out);
    fs.remove_all(dir);
    let one = yb(cc, p, ["--target=linux", "--arch=x64"]);
    yt.check("two CLI overrides restore single platform layout", one.code == 0 &&
        fs.is_file(dir + "demo") && !fs.exists(arm) && !fs.exists(win), one.out);
    fs.remove_all(dir);
    let targets = yb(cc, p, ["--arch=x64", "--no-cache"]);
    yt.check("architecture override keeps targets and bypasses caches", targets.code == 0 &&
        fs.is_file(native) && fs.is_file(win) && !fs.exists(arm) && !len(yt.files(dir, "", ".yi")), targets.out);
    fs.remove_all(dir);
    mk(manifest, base + "target = ['win']\narch = 'x64'\n");
    let single = yb(cc, p, []);
    yt.check("singleton arrays keep existing paths", single.code == 0 && fs.is_file(dir + "win/demo.exe"), single.out);
}

// ── 6. errors: the dependency graph ──────────────────────────────────────
def graph() {
    let g = D + "/g";
    mk(g + "/c1/y.toml", "[package]\nname = \"c\"\nlib = \"c.y\"\n");
    mk(g + "/c1/c.y", "def v() -> long { 1 };\n");
    mk(g + "/c2/y.toml", "[package]\nname = \"c\"\nlib = \"c.y\"\n");
    mk(g + "/c2/c.y", "def v() -> long { 2 };\n");
    mk(g + "/a/y.toml", "[package]\nname = \"a\"\nlib = \"a.y\"\n[dependencies]\nc = { path = \"../c1\" }\n");
    mk(g + "/a/a.y", "import c;\ndef av() -> long { c.v() };\n");
    mk(g + "/b/y.toml", "[package]\nname = \"b\"\nlib = \"b.y\"\n[dependencies]\nc = { path = \"../c2\" }\n");
    mk(g + "/b/b.y", "import c;\ndef bv() -> long { c.v() };\n");
    mk(g + "/nolib/y.toml", "[package]\nname = \"nolib\"\n[bin]\nx = \"x.y\"\n");
    mk(g + "/cy1/y.toml", "[package]\nname = \"cy1\"\nlib = \"l.y\"\n[dependencies]\ncy2 = { path = \"../cy2\" }\n");
    mk(g + "/cy2/y.toml", "[package]\nname = \"cy2\"\nlib = \"l.y\"\n[dependencies]\ncy1 = { path = \"../cy1\" }\n");
    mk(g + "/app/main.y", "import a;\nimport b;\nprint((a.av() * 10 + b.bv()) as str + \"\\n\");\n");
    let app = g + "/app";
    let head = "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\n";
    foreach (t in [["a missing dependency", "error: cannot read '../nowhere/y.toml'", "x = { path = \"../nowhere\" }"],
                   ["a dependency that is another package", "error: dependency 'x' (../c1) is package 'c'", "x = { path = \"../c1\" }"],
                   ["a dependency without a lib", "error: package 'nolib' (../nolib) has no lib to import", "nolib = { path = \"../nolib\" }"],
                   ["a cycle", "error: dependency cycle: app -> cy1 -> cy2 -> cy1", "cy1 = { path = \"../cy1\" }"],
                   ["one name from two places", "error: package 'c' comes from two places: ../c1 (for a) and ../c2 (for b)",
                    "a = { path = \"../a\" }\nb = { path = \"../b\" }"]]) {
        yt.write(app + "/y.toml", head + t[2] + "\n");
        fails(t[0], t[1], app, []);
    };
    yt.write(app + "/y.toml", head + "a = { path = \"../a\" }\nb = { path = \"../b\" }\nc = { path = \"../c2\" }\n");
    let b = yb(ycc_bin(), app, []);
    if (b.code == 0) {
        runs("the project's own dependency settles a name", "22", app + "/build/app", []);
    } else {
        yt.fail("the project's own dependency settles a name", yt.clip(b.out, 300));
    };
    fs.remove_all(app + "/build");
    yt.write(app + "/build", "");
    fails("a build directory that cannot be made", "error: cannot create directory 'build'", app, []);
    fs.remove_file(app + "/build");
    same_text("vendor: no git dependencies", "nothing to vendor: no git dependencies", in_dir(ycc_bin(), app, ["vendor"]).out);
};

// ── 6b. two packages defining one y_ name ────────────────────────────────
// `y_` is not a namespace: such a def is emitted under its bare name because
// generated code calls it by a fixed label. The linker once kept whichever body
// the compile order put last; both orders are refused now.
def y_names() {
    let p = D + "/p6b";
    foreach (n in ["aa", "bb"]) {
        mk(p + "/" + n + "/y.toml", "[package]\nname = \"" + n + "\"\nlib = \"" + n + ".y\"\n");
        mk(p + "/" + n + "/" + n + ".y", "export { who };\ndef who() -> str { y_who() };\ndef y_who() -> str { \"from " + n + "\" };\n");
    };
    mk(p + "/app/main.y", "import aa;\nimport bb;\nprintln(aa.who(), \" \", bb.who());\n");
    foreach (o in [["aa", "bb"], ["bb", "aa"]]) {
        mk(p + "/app/y.toml", "[package]\nname = \"app\"\n\n[dependencies]\n" + o[0] + " = { path = \"../" + o[0] + "\" }\n"
            + o[1] + " = { path = \"../" + o[1] + "\" }\n\n[bin]\napp = \"main.y\"\n");
        let r = yb(ycc_bin(), p + "/app", ["."]);
        // the whole message, verbatim: what a user reads, and what the coverage
        // suite matches the diagnostic against
        let msg = "error: duplicate y_ name 'y_who': '" + o[0] + "' and '" + o[1] + "' both define it -- a y_ name is a fixed label generated code calls by, not a name in a namespace, so only one body could be linked; rename one";
        yt.check("two packages defining one y_ name is an error (" + o[0] + ", " + o[1] + ")",
            !fs.exists(p + "/app/build/app") && yt.has_line(r.out, msg), yt.clip(r.out, 200));
        fs.remove_all(p + "/app/build");
    };
    // a package's own y_ name -- one no std unit defines -- is no collision
    let s = D + "/p6c";
    mk(s + "/solo/y.toml", "[package]\nname = \"solo\"\nlib = \"solo.y\"\n");
    mk(s + "/solo/solo.y", "export { go };\ndef y_solo_marker() -> long { 9 };\ndef go() -> long { y_solo_marker() };\n");
    mk(s + "/soloapp/y.toml", "[package]\nname = \"soloapp\"\n\n[dependencies]\nsolo = { path = \"../solo\" }\n\n[bin]\nsoloapp = \"main.y\"\n");
    mk(s + "/soloapp/main.y", "import solo;\nprintln(solo.go());\n");
    let r = yb(ycc_bin(), s + "/soloapp", ["."]);
    let o = yc.run_bin(s + "/soloapp/build/soloapp", [], "", 10).out;
    yt.check("a package's own y_ name is not a collision", o == "9\n", "built: " + yt.clip(r.out, 150) + " / run '" + o + "'");
};

// ── 7. git dependencies ──────────────────────────────────────────────────
// -c user.*, commit.gpgsign and tag.gpgsign so the throwaway repo needs no
// identity and a developer whose global config signs gets neither a pinentry
// prompt nor, with no tty, an empty repo that blames the compiler.
def gitc(repo: str, args: [str]) -> yt.Res {
    yt.exe2(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false",
        "-c", "tag.gpgsign=false"] + args)
};

def git() {
    if (!yt.have("git")) {
        yt.skip("git dependencies", "no git");
        return;
    };
    let r = D + "/repo";
    let w = D + "/gp";
    fs.make_dirs(r);
    yt.exe2(["git", "-C", r, "init", "--quiet"]);
    yt.write(r + "/y.toml", "[package]\nname = \"gl\"\nlib = \"gl.y\"\n");
    yt.write(r + "/gl.y", "def v() -> long { 1 };\n");
    let payload = "A".repeat(65536) + "\0Z";
    mk(r + "/data/payload.bin", payload);
    gitc(r, ["add", "-A"]);
    gitc(r, ["commit", "--quiet", "-m", "one"]);
    gitc(r, ["tag", "v1"]);
    yt.write(r + "/gl.y", "def v() -> long { 2 };\n");
    gitc(r, ["commit", "--quiet", "-am", "two"]);
    let c2 = chomp(yt.exe(["git", "-C", r, "rev-parse", "HEAD"]).out);
    mk(w + "/y.toml", "[package]\nname = \"gp\"\n[bin]\ngp = \"main.y\"\n[dependencies]\ngl = { git = \"" + r + "\" }\n");
    mk(w + "/main.y", "import gl;\nprint(gl.v() as str + \"\\n\");\n");
    let fetched = "fetching gl (" + r + ")\ncompiling gl\nbuilt build/gp";
    fails("locked: require a pin before fetching", "error: Git dependency 'gl' has no matching pin in y.lock", w, ["--locked"]);
    yt.check("locked: a missing pin leaves the lockfile absent", !fs.exists(w + "/y.lock"), "");
    fs.make_dir(w + "/build");
    yt.write(w + "/build/git", "");
    fails("git: the checkout directory must be usable", "error: cannot create 'build/git'", w, []);
    fs.remove_file(w + "/build/git");
    let b = yb(ycc_bin(), w, []);
    if (b.code == 0) {
        same_text("git: fetched, then compiled", fetched, b.out);
        runs("git: the default branch", "2", w + "/build/gp", []);
    } else {
        yt.fail("git: a git dependency builds", yt.clip(b.out, 300));
    };
    let plan = yb(ycc_bin(), w, ["--build-plan", "--locked", "--offline"]);
    yt.check("build plan reports verified inputs and a warm object hit", plan.code == 0 &&
        plan.out.contains("plan target linux/") && plan.out.contains("plan compiler ") &&
        plan.out.contains("plan gl git ") && plan.out.contains("plan gl cache hit ") &&
        plan.out.contains("plan gp interface gl "), yt.clip(plan.out, 1100));
    let lock = yt.read(w + "/y.lock");
    yt.check("git: y.lock pins the commit and source tree", yt.has_line(lock, "commit = \"" + c2 + "\"") &&
        yt.has_line(lock, "rev = \"\"") && lock.contains("tree = \"sha256-v2:"),
        yt.clip(lock, 300));
    yt.write(r + "/gl.y", "def v() -> long { 3 };\n");
    gitc(r, ["commit", "--quiet", "-am", "three"]);
    same_text("git: a pinned dependency is not fetched again", "built build/gp", yb(ycc_bin(), w, []).out);
    runs("git: ... and stays at its commit", "2", w + "/build/gp", []);
    let local = yb(ycc_bin(), w, ["--locked", "--offline"]);
    yt.check("offline: an existing pinned checkout builds", local.code == 0 && !local.out.contains("fetching")
        && yt.read(w + "/y.lock") == lock, local.out);
    let checkout = "build/git/gl-" + c2;
    yt.write(w + "/" + checkout + "/gl.y", "def v() -> long { 99 };\n");
    fails("locked: reject a modified checkout even with cached objects",
        "error: Git dependency 'gl' does not match its locked tree at '" + checkout + "'", w, ["--locked", "--offline"]);
    yt.write(w + "/" + checkout + "/gl.y", "def v() -> long { 2 };\n");
    yt.write(w + "/" + checkout + "/data/payload.bin", payload[:len(payload) - 1]);
    fails("locked: verify binary bytes after the first digest chunk",
        "error: Git dependency 'gl' does not match its locked tree at '" + checkout + "'", w, ["--locked", "--offline"]);
    yt.write(w + "/" + checkout + "/data/payload.bin", payload);
    let tree_at = index_of(lock, "tree = ");
    if (tree_at >= 0) {
        yt.write(w + "/y.lock", lock[:tree_at] + "tree = \"invalid\"\n");
        fails("locked: reject a malformed tree identity",
            "error: Git dependency 'gl' has an invalid tree identity in y.lock", w, ["--locked"]);
        yt.write(w + "/y.lock", lock[:tree_at]);
        fails("offline: old locks cannot authenticate local files",
            "error: Git dependency 'gl' has no current tree identity in y.lock; run ycc build online to refresh it", w, ["--offline"]);
        let upgraded = yb(ycc_bin(), w, []);
        yt.check("build: upgrade a legacy lock from its pinned commit", upgraded.code == 0 && yt.read(w + "/y.lock") == lock, upgraded.out);
        yt.write(w + "/y.lock", lock.replace("sha256-v2:", "sha256-v1:"));
        fails("offline: a v1 digest needs a refresh",
            "error: Git dependency 'gl' has no current tree identity in y.lock; run ycc build online to refresh it", w, ["--offline"]);
        let renewed = yb(ycc_bin(), w, []);
        yt.check("build: replace a v1 digest, the commit kept", renewed.code == 0 && yt.read(w + "/y.lock") == lock, renewed.out);
    };
    fs.remove_file(w + "/y.lock");
    same_text("git: without y.lock it moves to the branch's head", fetched, yb(ycc_bin(), w, []).out);
    runs("git: ... the new commit", "3", w + "/build/gp", []);
    edit(w + "/y.toml", "gl = { git = \"" + r + "\" }", "gl = { git = \"" + r + "\", rev = \"v1\" }");
    yb(ycc_bin(), w, []);
    runs("git: a rev", "1", w + "/build/gp", []);
    yt.check("git: y.lock records the rev", yt.has_line(yt.read(w + "/y.lock"), "rev = \"v1\""), yt.clip(yt.read(w + "/y.lock"), 300));
    agree("a git dependency", w, []);
    same_text("vendor: copies the git dependencies", "vendored gl (vendor/gl)", in_dir(ycc_bin(), w, ["vendor"]).out);
    yt.check("vendor: the package without its .git", fs.is_file(w + "/vendor/gl/y.toml") && !fs.exists(w + "/vendor/gl/.git"),
        join(yt.ls(w + "/vendor/gl"), " "));
    fs.remove_all(w + "/build");
    same_text("vendor: a vendored dependency is not fetched", "compiling gl\nbuilt build/gp", yb(ycc_bin(), w, []).out);
    runs("vendor: ... and is the one built", "1", w + "/build/gp", []);
    let vendored = yb(ycc_bin(), w, ["--locked", "--offline"]);
    yt.check("offline: a vendored pinned dependency builds", vendored.code == 0 &&
        !vendored.out.contains("fetching"), vendored.out);
    agree("a vendored dependency", w, []);
    mk(w + "/vendor/gl/extra.y", "def v() -> long { 99 };\n");
    fails("offline: reject an added vendor file", "error: Git dependency 'gl' does not match its locked tree at 'vendor/gl'", w, ["--offline"]);
    fs.remove_file(w + "/vendor/gl/extra.y");
    fs.remove_file(w + "/vendor/gl/gl.y");
    yt.write(w + "/original.y", "def v() -> long { 1 };\n");
    yt.exe2(["ln", "-s", "../../original.y", w + "/vendor/gl/gl.y"]);
    fails("offline: reject a vendor symlink even if the target has identical bytes",
        "error: Git dependency 'gl' does not match its locked tree at 'vendor/gl'", w, ["--locked", "--offline"]);
    fs.remove_all(w + "/vendor");
    fails("offline: missing pinned sources are an error", "error: Git dependency 'gl' is unavailable offline", w, ["--offline"]);
    yt.write(w + "/vendor", "");
    fails_cmd("vendor", "vendor: a copy that fails", "error: vendoring 'gl' failed", w, []);
    fs.remove_file(w + "/vendor");
    mk(D + "/gq/y.toml", "[package]\nname = \"gp\"\n[bin]\ngp = \"main.y\"\n[dependencies]\ngl = { git = \"" + D + "/nope\" }\n");
    fails("git: a fetch that fails", "error: fetching 'gl' from " + D + "/nope failed", D + "/gq", []);
};

// Objects remain mode-neutral. Switching goals must relink the binary without
// rebuilding its dependency, including packages dispatched to child compilers.
def optimization_goals() -> void {
    let app = D + "/run";
    mk(D + "/dep/y.toml", "[package]\nname = \"dep\"\nlib = \"lib.y\"\n");
    mk(D + "/dep/lib.y", "def f(x: long) -> long { if (x < 0) { return 42; }; x + 7 };\nexport { f };\n");
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\ndep = { path = \"../dep\" }\n");
    mk(app + "/main.y", "import dep;\nprintln(dep.f(-1));\n");
    let fast = in_dir(ycc_bin(), D, ["build", "--optimize", "speed", "run"]);
    let fast_bytes = yt.bytes_of(app + "/build/app");
    let obj = yt.bytes_of(app + "/build/obj/dep.yo");
    yt.check("speed project builds", fast.code == 0, fast.out);
    runs("speed project output", "42", app + "/build/app", []);
    let small = in_dir(ycc_bin(), D, ["build", "--optimize=size", "run"]);
    yt.check("size project reuses dependency objects", small.code == 0 && !small.out.contains("compiling ")
        && obj == yt.bytes_of(app + "/build/obj/dep.yo"), small.out);
    yt.check("size project is smaller", yt.bytes_of(app + "/build/app").length < fast_bytes.length, "size did not decrease");
    runs("size project output", "42", app + "/build/app", []);
    let again = in_dir(ycc_bin(), D, ["build", "--optimize=speed", "run"]);
    yt.check("switching back to speed restores bytes", again.code == 0 && fast_bytes == yt.bytes_of(app + "/build/app"), again.out);
    agree("size optimization", app, ["--optimize=size"]);
};

// A project can ask for the obfuscation mode, seed, layout, std-body pass and
// map in y.toml; the command line still wins.
def project_obfuscation() -> void {
    let app = D + "/obf";
    mk(app + "/y.toml", "[package]\nname = \"po\"\nobfuscate = \"full\"\nobfuscate_seed = \"13\"\nobfuscate_map = \"map.txt\"\n[bin]\npo = \"main.y\"\n");
    mk(app + "/main.y", "println(\"PKG_OBF \" + (6 * 7) as str);\n");
    let b = yb(ycc_bin(), app, []);
    yt.check("obf manifest builds", b.code == 0, b.out);
    runs("obf manifest output", "PKG_OBF 42", app + "/build/po", []);
    let mp = app + "/map.txt";
    yt.check("obf manifest map is written",
        fs.is_file(mp) && yt.read(mp).contains("build="), "missing manifest map");
    let first = yt.bytes_of(app + "/build/po");
    let again = yb(ycc_bin(), app, []);
    yt.check("obf manifest is reproducible", again.code == 0 && first == yt.bytes_of(app + "/build/po"), again.out);
    mk(app + "/y.toml", "[package]\nname = \"po\"\nobfuscate = \"bogus\"\n[bin]\npo = \"main.y\"\n");
    fails("obf manifest refuses a bad mode", "ycc: --ob wants off or full, got 'bogus'", app, []);
    mk(app + "/y.toml", "[package]\nname = \"po\"\nobfuscate = \"full\"\n[bin]\npo = \"main.y\"\n");
    fails("obf manifest refuses -g", "error: -g cannot combine with obfuscation (symbols and line tables expose the layout)", app, ["-g"]);
    mk(app + "/y.toml", "[package]\nname = \"po\"\nobfuscate = \"full\"\nobfuscate_seed = \"x\"\n[bin]\npo = \"main.y\"\n");
    fails("obf manifest refuses a bad seed", "error: y.toml: obfuscate_seed 'x' is not a number", app, []);
    mk(app + "/y.toml", "[package]\nname = \"po\"\nobfuscate = \"full\"\n[bin]\npo = \"main.y\"\n");
    let wb = yb(ycc_bin(), app, ["--target=win"]);
    yt.check("obf manifest seals a Windows PE", wb.code == 0
        && fs.is_file(app + "/build/win/po.exe"), wb.out);
    mk(app + "/y.toml", "[package]\nname = \"po\"\nobfuscate_map = \"map.txt\"\n[bin]\npo = \"main.y\"\n");
    fails("obf manifest refuses a map without a mode", "error: y.toml: obfuscate_map needs obfuscate", app, []);
};

def lifetime_cache() -> void {
    let root = D + "/effects";
    let app = root + "/app";
    let leaf = root + "/leaf/lib.y";
    mk(root + "/leaf/y.toml", "[package]\nname = \"leaf\"\nlib = \"lib.y\"\n");
    mk(leaf, "def text(s: str) -> str { \"one\" };\n");
    mk(root + "/middle/y.toml", "[package]\nname = \"middle\"\nlib = \"lib.y\"\n[dependencies]\nleaf = { path = \"../leaf\" }\n");
    mk(root + "/middle/lib.y", "import leaf;\ndef text(s: str) -> str { leaf.text(s) };\n");
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\nmiddle = { path = \"../middle\" }\n");
    mk(app + "/main.y", "import middle;\nlet kept = { s: \"\" };\nfor i in 0..3 { kept.s = middle.text(\"value\"); };\nprintln(kept.s);\n");
    let flags = ["--gc=never"];
    let first = yb(ycc_bin(), app, flags);
    yt.check("the initial allocation-free package chain builds", first.code == 0, first.out);
    mk(leaf, "def text(s: str) -> str { \"two\" };\n");
    let unchanged = yb(ycc_bin(), app, flags);
    yt.check("a body edit with the same effects preserves the importer's cache hit",
        unchanged.code == 0 && unchanged.out.contains("compiling leaf") &&
        !unchanged.out.contains("compiling middle"), unchanged.out);
    mk(leaf, "def text(s: str) -> str { s + \"!\" };\n");
    let incremental = yb(ycc_bin(), app, flags);
    fs.remove_all(app + "/build");
    let clean = yb(ycc_bin(), app, flags);
    yt.check("an effect-only change invalidates the intermediate package",
        incremental.out.contains("compiling middle"), incremental.out);
    yt.check("clean and incremental allocation checks agree",
        incremental.code != 0 && clean.code == incremental.code &&
        clean.out.contains("lifetime: cannot prove reclamation") &&
        built_lines(clean.out) == built_lines(incremental.out), incremental.out + clean.out);
};

def project_gc() -> void {
    let app = D + "/gc";
    mk(app + "/y.toml", "[package]\nname = \"app\"\ngc = \"auto\"\n[bin]\napp = \"main.y\"\n");
    mk(app + "/main.y", "let a: [[long]] = [];\nfor i in 0..3 { a += [i]; };\nprintln(a[2][0]);\n");
    let plain = yt.raw_cmd([ycc_bin(), "build"]);
    plain.cwd = app;
    plain.merge = true;
    let hosted = yt.run(plain);
    yt.check("a project can select automatic collection", hosted.code == 0, hosted.out);
    runs("the hosted project runs", "2", app + "/build/app", []);
    let checked = yb(ycc_bin(), app, ["--gc=never"]);
    yt.check("the CLI overrides the project memory mode", checked.code != 0 &&
        checked.out.contains("lifetime: cannot prove reclamation"), checked.out);
    plain.argv = [ycc_bin(), "build", "--target=kernel"];
    let kernel = yt.run(plain);
    yt.check("a kernel manifest rejects the collector", kernel.code != 0 &&
        kernel.out.contains("y.toml: kernel builds need gc = \"never\""), kernel.out);
    edit(app + "/y.toml", "gc = \"auto\"", "gc = \"unknown\"");
    fails("an invalid manifest memory mode", "error: y.toml:3: gc must be \"never\", \"auto\", \"always\", \"stress\" or \"poison\"", app, []);
};

// Inherent methods follow a factory result even when the caller does not
// import the defining package. Their defaults are part of its cache key.
def transitive_methods() -> void {
    let app = D + "/app";
    let lib = D + "/boxes/lib.y";
    mk(D + "/boxes/y.toml", "[package]\nname = \"boxes\"\nlib = \"lib.y\"\n");
    mk(lib, "type Box = { value: long };\n"
        + "def create() -> Box { { value: 10 } };\n"
        + "def (b: Box) add(by: long = 2) -> long { b.value + by };\n");
    mk(D + "/factory/y.toml", "[package]\nname = \"factory\"\nlib = \"lib.y\"\n"
        + "[dependencies]\nboxes = { path = \"../boxes\" }\n");
    mk(D + "/factory/lib.y", "import boxes;\ndef make() -> boxes.Box { boxes.create() };\n");
    mk(D + "/client/y.toml", "[package]\nname = \"client\"\nlib = \"lib.y\"\n"
        + "[dependencies]\nfactory = { path = \"../factory\" }\n");
    mk(D + "/client/lib.y", "import factory;\ndef read() -> long { factory.make().add() };\n");
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n"
        + "[dependencies]\nclient = { path = \"../client\" }\n");
    mk(app + "/main.y", "import client;\nprintln(client.read());\n");
    let first = yb(ycc_bin(), app, []);
    yt.check("transitive factory build", first.code == 0, first.out);
    if (first.code != 0) { return; };
    runs("method available through factory", "12", app + "/build/app", []);
    edit(lib, "long = 2", "long = 3");
    let next = yb(ycc_bin(), app, []);
    yt.check("updated method default", next.code == 0, next.out);
    runs("transitive method cache", "13", app + "/build/app", []);
    let worker = yb(ycc_bin(), app, ["--one", "client"]);
    yt.check("worker sees the defining package", worker.code == 0, worker.out);
};

// A name-only change must invalidate even a cached intermediate importer.
def named_arguments() -> void {
    let app = D + "/app";
    let lib = D + "/items/lib.y";
    mk(D + "/items/y.toml", "[package]\nname = \"items\"\nlib = \"lib.y\"\n");
    mk(lib, "type Item = { value: long };\n"
        + "def make(value: long) -> Item { { value: value } };\n"
        + "def (item: Item) total(factor = 2, bias = 0, plus = 0) -> long { item.value * factor + bias + plus };\n");
    mk(D + "/middle/y.toml", "[package]\nname = \"middle\"\nlib = \"lib.y\"\n"
        + "[dependencies]\nitems = { path = \"../items\" }\n");
    mk(D + "/middle/lib.y", "import items;\ndef mark(n: long) -> long { println(n); n };\n"
        + "def value() -> long { items.make(value: mark(1)).total(plus: mark(3), factor: mark(4)) };\n");
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n"
        + "[dependencies]\nmiddle = { path = \"../middle\" }\n");
    mk(app + "/main.y", "import middle;\nprintln(middle.value());\n");
    let first = yb(ycc_bin(), app, []);
    yt.check("named method arguments across packages", first.code == 0, first.out);
    if (first.code != 0) { return; };
    runs("receiver then source order, skipping a default", "1\n3\n4\n7", app + "/build/app", []);
    edit(lib, "factor", "multiplier");
    let changed = yb(ycc_bin(), app, []);
    yt.check("a parameter rename invalidates its callers", changed.code != 0 &&
        changed.out.contains("unknown named argument 'factor'"), changed.out);
};

def qualified_types() -> void {
    let app = D + "/app";
    mk(D + "/devices/y.toml", "[package]\nname = \"devices\"\nlib = \"lib.y\"\n");
    mk(D + "/devices/lib.y", yt.read(yc.ROOT + "/test/y/native/devices.y"));
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n"
        + "[dependencies]\ndevices = { path = \"../devices\" }\n");
    let main = yt.read(yc.ROOT + "/test/y/native/t987_modules.y");
    mk(app + "/main.y", "import devices;\n" + main[index_of(main, "\n") + 1:]);
    let first = yb(ycc_bin(), app, []);
    yt.check("qualified cases and readonly signatures", first.code == 0, first.out);
    if (first.code != 0) { return; };
    runs("case identity across packages", "9\n10", app + "/build/app", []);
    edit(app + "/main.y", "devices.Fd(9)", "9");
    let bad = yb(ycc_bin(), app, []);
    yt.check("cached distinct type", bad.code != 0 && bad.out.contains("expected devices.Fd"), bad.out);
    mk(D + "/devices/lib.y", "export { work };\ndef start() -> long { let t = spawn { 1 }; join t }\ndef work() -> long { start() }\n");
    mk(app + "/main.y", "import devices;\ndef main() -> long { devices.work() }\nexit(main());\n");
    let unsafe = yb(ycc_bin(), app, ["--gc=never"]);
    yt.check("lifetime witness across packages", unsafe.code != 0 && unsafe.out.contains("main → devices.work → start → spawn") &&
        unsafe.out.contains("lib.y:2:"), unsafe.out);
    mk(D + "/devices/lib.y", "export { pure, make_label };\ndef pure(x: long) -> long { x * 2 + 1 }\ndef make_label(x: long) -> str { f\"v={x}\" }\n");
    mk(app + "/main.y", "import devices;\ndef ok(x: long) noalloc -> long { devices.pure(x) }\nprintln(ok(4));\n");
    let pok = yb(ycc_bin(), app, []);
    yt.check("noalloc across packages accepts inferred noalloc", pok.code == 0, pok.out);
    if (pok.code == 0) { runs("noalloc across packages output", "9", app + "/build/app", []); };
    mk(app + "/main.y", "import devices;\ndef bad(x: long) noalloc -> void { println(devices.make_label(x)); }\nbad(4);\n");
    let pbad = yb(ycc_bin(), app, []);
    yt.check("noalloc across packages rejects allocating callee", pbad.code != 0 &&
        pbad.out.contains("'bad' is noalloc, but calls 'devices.make_label', which allocates"), pbad.out);
};

def in_work(body: () -> void) -> () -> void {
    () => {
        D = yt.tmp_dir("pkg");
        body();
        fs.remove_all(D);
    }
};

def std_cache() -> void {
    let app = D + "/cache";
    let std = app + "/src/y/std/";
    mk(app + "/y.toml", "[package]\nname = \"demo\"\nlib = \"lib.y\"\n[bin]\ndemo = \"main.y\"\n");
    mk(app + "/main.y", "import demo;\nprintln(demo.foo())\n");
    mk(app + "/lib.y", "import std.zlib;\nimport std.sort;\ndef foo() -> long { if false { return 4 }; zlib.adler32(b\"\") + sort.by([2,1], (a,b) => a < b)[0] }\n");
    for file in ["zlib.y", "sort.y", "sort.generic.y"] { mk(std + file, yt.read(yc.ROOT + "/src/y/std/" + file)) }
    let args = ["--offline", "--std=source", "."];
    for phase in 0..4 {
        if phase == 1 { edit(std + "zlib.y", "adler: long = 1", "adler: long = 7") }
        if phase == 2 { edit(std + "sort.generic.y", "if (n < 2)", "if (n < 3)") }
        let build = yb(ycc_bin(), app, args);
        yt.check("std cache phase " + phase as str, build.code == 0 && build.out.contains("compiling demo") == (phase < 3), build.out);
        runs("std cache result", ["2", "8", "9", "9"][phase], app + "/build/demo", [])
    }
    let flags = ["--warnings=extra"] + args;
    let extra = yb(ycc_bin(), app, flags);
    let warning = "the condition is always false";
    yt.check("warning level invalidates the object", extra.code == 0 && extra.out.contains("compiling demo") && extra.out.contains(warning), extra.out);
    let warm = yb(ycc_bin(), app, flags);
    yt.check("warm extra warnings", warm.code == 0 && !warm.out.contains("compiling demo") && warm.out.count(warning) == 1, warm.out);
    let normal = yb(ycc_bin(), app, args);
    yt.check("default level clears extra warnings", normal.code == 0 && normal.out.contains("compiling demo") && !normal.out.contains(warning), normal.out)
}

def standalone_cache() -> void {
    let cc = ycc_bin();
    def invoke(args: [str]) -> yt.Res {
        let c = yt.raw_cmd([cc] + args);
        c.env = ["XDG_CACHE_HOME=" + D + "/cache"];
        c.cwd = D;
        yt.run(c)
    };
    mk(D + "/main.y", "import helper;\ndef render(n: long) -> str { n as str }\nprintln(render(helper.value()), argv()[1]);\n");
    mk(D + "/helper.y", "def value() -> long { 7 };\n");
    let cold = invoke(["run", "--build-plan", "main.y", "--", "a"]);
    let warm = invoke(["run", "--build-plan", "main.y", "--", "b"]);
    yt.check("run caches code, not arguments", cold.code == 0 && cold.out == "7a\n" &&
        warm.code == 0 && warm.out == "7b\n" && warm.err.contains("resolve hit") && warm.err.contains("image hit"), cold.err + warm.err);
    edit(D + "/helper.y", "7", "8");
    let edit_run = invoke(["run", "--build-plan", "main.y", "--", "b"]);
    yt.check("local import invalidates image but reuses caller", edit_run.code == 0 && edit_run.out == "8b\n" &&
        edit_run.err.contains("image miss") && edit_run.err.contains(" functions ir ") &&
        !edit_run.err.contains(" functions ir 0/"), edit_run.err);
    let build = invoke(["--build-plan", "main.y", "-o", "out"]);
    yt.check("run and standalone compilation share images", build.code == 0 && build.err.contains("image hit"), build.err);
    runs("restored standalone executable", "8c", D + "/out", ["c"]);
    let run = ["run", "--build-plan", "main.y"];
    mk(D + "/main.y", "import math;\nembed DATA from \"data\";\nprintln(math.gcd(6, 4), DATA);\n");
    mk(D + "/data", "a");
    let first = invoke(run);
    mk(D + "/data", "b");
    let embedded = invoke(run);
    yt.check("embed content invalidates resolution", first.out == "2a\n" && embedded.out == "2b\n" &&
        embedded.err.contains("resolve miss"), first.err + embedded.err);
    mk(D + "/math.y", "def gcd(a: long, b: long) -> long { a + b };\n");
    let shadow = invoke(run);
    yt.check("new local module shadows cached std import", shadow.out == "10b\n" &&
        shadow.err.contains("resolve miss"), shadow.err);
    mk(D + "/math.linux.y", "def gcd(a: long, b: long) -> long { a - b };\n");
    let overlay = invoke(run);
    fs.remove_file(D + "/math.linux.y");
    let removed = invoke(run);
    yt.check("overlay appearance and removal invalidate resolution", overlay.out == "2b\n" &&
        removed.out == "10b\n", overlay.err + removed.err);
    mk(D + "/main.y", "import helper;\nprintln(helper.NUMBER);\n");
    mk(D + "/helper.y", "const NUMBER = #{ ycc_define(\"N\") ?? \"1\" }#;\n");
    let generated = invoke(run);
    let updated = invoke(["run", "--build-plan", "-D", "N=2", "main.y"]);
    yt.check("transitive meta always resolves", generated.out == "1\n" && updated.out == "2\n" &&
        updated.err.contains("resolve dynamic (meta)"), generated.err + updated.err);
    let stats = invoke(["cache", "stats"]);
    let prune = invoke(["cache", "prune"]);
    let after = invoke(["cache", "stats"]);
    yt.check("one slot per source and target, then prune", stats.out.starts_with("1 image,") &&
        prune.code == 0 && after.out == "0 images, 0 bytes\n", stats.out + prune.err + after.out);
};

def image_cache() -> void {
    let app = D + "/app";
    let cc = ycc_bin();
    mk(D + "/lib/y.toml", "[package]\nname = \"dep\"\nlib = \"lib.y\"\n");
    mk(D + "/lib/lib.y", "def value() -> long { 41 };\n");
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\ndep = { path = \"../lib\" }\n");
    mk(app + "/main.y", "import dep;\nprintln(dep.value());\n");
    let plan = ["--build-plan"];
    let cold = yb(cc, app, plan);
    let bin = app + "/build/app";
    let original = yt.bytes_of(bin);
    fs.remove_file(bin);
    let warm = yb(cc, app, plan);
    yt.check("image hit restores missing output", cold.code == 0 && warm.code == 0 &&
        warm.out.contains("plan dep resolve hit") && warm.out.contains("plan app resolve hit") &&
        warm.out.contains("plan app image hit") && warm.out.contains("plan app materialize skipped") &&
        yt.bytes_of(bin) == original, cold.out + warm.out);
    let meta = app + "/build/obj/units.ym";
    yt.write(meta, "ycc-units 1\nbad metadata");
    let fallback = yb(cc, app, plan);
    yt.check("damaged summaries recover from current objects", fallback.code == 0 &&
        fallback.out.contains("plan dep cache hit") && fallback.out.contains("plan app image hit") &&
        fallback.out.contains("plan app materialize already loaded") &&
        yt.bytes_of(bin) == original && !yt.read(meta).contains("bad metadata"), fallback.out);
    yt.write(app + "/build/obj/app.yi.yr", "bad snapshot");
    let recovery = yb(cc, app, plan);
    yt.check("invalid resolution falls back before image lookup", recovery.code == 0 &&
        recovery.out.contains("plan app resolve miss") && recovery.out.contains("plan app image hit"), recovery.out);
    edit(D + "/lib/lib.y", "41", "42");
    let changed = yb(cc, app, plan);
    yt.check("body change relinks cached entry IR", changed.code == 0 && changed.out.contains("plan app image miss") &&
        changed.out.contains("plan app entry hit"), changed.out);
    runs("relinked dependency", "42", bin, []);
    let incremental = yt.bytes_of(bin);
    let clean = yb(cc, app, ["--no-cache"]);
    yt.check("incremental matches uncached", clean.code == 0 && clean.out.contains("compiling dep") &&
        yt.bytes_of(bin) == incremental, clean.out);
    yt.write(app + "/build/obj/app.yi", "ycc-image 1\n99999999999999999999:");
    yt.write(app + "/build/obj/app.ye", "broken");
    let repaired = yb(cc, app, plan);
    yt.check("invalid image and entry rebuild", repaired.code == 0 && repaired.out.contains("plan app entry miss") &&
        yt.bytes_of(bin) == incremental, repaired.out);
    let cleared = in_dir(cc, app, ["clean"]);
    yt.check("clean removes summaries and function work, not output",
        !fs.is_file(meta) && !fs.is_file(app + "/build/obj/dep.yf") && fs.is_file(bin), cleared.out);
    let rebuilt = yb(cc, app, plan);
    yt.check("clean removes both cache levels", cleared.code == 0 && rebuilt.code == 0 &&
        rebuilt.out.contains("compiling dep") && rebuilt.out.contains("plan app resolve miss") &&
        rebuilt.out.contains("plan app entry miss"), rebuilt.out);
};

def function_cache() -> void {
    let app = D + "/app";
    let cc = ycc_bin();
    let file = app + "/main.y";
    let bin = app + "/build/app";
    let cache = app + "/build/obj/app.yi.yf";
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n");
    mk(file, "const STEP = 5;\n"
        + "def bump(x: long) -> long { x + 1 }\n"
        + "def sum(xs: [long]) -> long { xs.map(bump).reduce((a,b) => a + b, 0) }\n"
        + "def make(x: long) -> (long) -> long { (y: long) => x + y }\n"
        + "def report(n: long) -> str { let box = { tag: \"ok\", value: n + STEP }; if n > 0 { box.tag + (box.value as str) } else { \"no\" } }\n"
        + "def inferred() { 2 }\ndef same(n: long) -> long { n * inferred() }\n"
        + "let add = make(3);\nprintln(report(sum([1,2,3])), \":\", add(same(2)));\n");
    def compare(label: str, want: str, reuse: bool) -> void {
        let build = yb(cc, app, ["--build-plan", "-g"]);
        let image = yt.bytes_of(bin);
        let hits = build.out.contains(" functions ir ") && !build.out.contains(" functions ir 0/");
        let fresh = yb(cc, app, ["--no-cache", "-g"]);
        yt.check(label, build.code == 0 && fresh.code == 0 && hits == reuse &&
            image == yt.bytes_of(bin), build.out + fresh.out);
        if build.code == 0 { runs(label + " output", want, bin, []) }
    }
    compare("cold functions", "ok14:7", false);
    // Move every UID, local spelling, .loc, string label and closure body.
    let prefix = "def extra(p: long) -> str { let r = { tag: \"pre\", value: p }; if p > 0 { r.tag } else { \"\" } }\n";
    mk(file, prefix + yt.read(file));
    compare("insert before closures and descriptors", "ok14:7", true);
    edit(file, "x + 1", "x + 3");
    compare("fused callback body", "ok20:7", true);
    edit(file, "STEP = 5", "STEP = 6");
    compare("folded global", "ok21:7", true);
    edit(file, prefix, "");
    compare("remove first descriptor user", "ok21:7", true);
    def rejected(label: str, detail: str) -> void {
        let before = yt.bytes_of(cache);
        let inc = yb(cc, app, ["-g"]);
        let fresh = yb(cc, app, ["-g", "--no-cache"]);
        yt.check(label, inc.code != 0 && inc.code == fresh.code && inc.out.contains(detail) &&
            inc.out == fresh.out && before == yt.bytes_of(cache), inc.out + fresh.out)
    }
    edit(file, "inferred() { 2 }", "inferred() { \"bad\" }");
    rejected("inferred return invalidates caller", "error:");
    edit(file, "inferred() { \"bad\" }", "inferred() { 4 }");
    yt.write(cache, "ycc-functions 1\n99999999999999999999:");
    compare("truncated function work", "ok21:11", false);
    mk(file, "def text(s: str) -> str { s }\ndef pure(s: str) noalloc -> str { text(s) }\nprintln(pure(\"hi\"));\n");
    compare("nonallocating chain", "hi", false);
    edit(file, "str { s }", "str { s + \"!\" }");
    rejected("effect-only change reaches promise", "noalloc");
    mk(file, "let text = \"a\";\ndef add_more() -> void { text += \"x\"; }\ndef current() -> str { text }\nadd_more(); println(current());\n");
    compare("string global with append", "ax", false);
    mk(file, "let before = 0;\n" + yt.read(file));
    compare("relocate string owner cell", "ax", true);
    edit(file, "text += \"x\"", "text = \"z\"");
    compare("remove last append to a global", "z", false);
    mk(file, "type Pair = { b: long, c: long };\ndef value(p: Pair) -> long { p.b }\n"
        + "def stable(x: long) -> long { x + 4 }\nprintln(value({ b: stable(5), c: 7 }));\n");
    compare("record input", "9", false);
    edit(file, "Pair = { b:", "Pair = { a: long, b:");
    edit(file, "value({ b:", "value({ a: 3, b:");
    compare("named type layout invalidates field reads", "9", true);
    mk(file, "type Pair = value { a: long, b: long }\ndef pick(p: Pair) -> long { p.a }\n"
        + "def use(p: Pair) -> long { pick(p) + p.a }\ndef stable(n: long) -> long { n + 1 }\n"
        + "println(stable(use({ a: 4, b: 7 })))\n");
    compare("private value passed to reader", "9", false);
    edit(file, "{ p.a }", "{ p = { a: 6, b: 0 }; p.a }");
    compare("reassigning parameter restores caller snapshot", "11", true);
    edit(file, "{ p = { a: 6, b: 0 }; p.a }", "{ p.b }");
    compare("restoring reader removes caller snapshot", "12", true);
    mk(file, "def left(n: long) -> long { if n == 0 { 1 } else { right(n - 1) } }\n"
        + "def right(n: long) -> long { if n == 0 { 2 } else { left(n - 1) } }\nprintln(left(3));\n");
    compare("mutually recursive component", "2", false);
    edit(file, "{ 2 }", "{ 3 }");
    compare("changed recursive peer", "3", true);
    let saved = yt.read(cache);
    yt.write(cache, saved[:len(saved) - 1] + "!");
    edit(file, "left(3)", "left(4)");
    compare("invalid function checksum", "1", false)
    // A large expanded tree skips the per-function index, not image reuse.
    mk(file, "let xs = [" + "1,".repeat(131072) + "1]; println(len(xs));\n");
    let large = yb(cc, app, ["--build-plan"]);
    let again = yb(cc, app, ["--build-plan"]);
    yt.check("large unit keeps the image cache", large.code == 0 && again.code == 0 &&
        large.out.contains("functions skipped (large unit)") && again.out.contains("image hit"),
        large.out + again.out);
    if large.code == 0 { runs("large unit output", "131073", bin, []) }
}

// A large imported record is encoded once per occurrence, even in the
// signatures of methods using the same receiver. Move a field in a nested
// declaration without touching the entry source or its field count.
def imported_shapes() -> void {
    let cc = ycc_bin();
    let app = D + "/app";
    let file = D + "/dep/lib.y";
    let bin = app + "/build/app";
    mk(D + "/dep/y.toml", "[package]\nname = \"dep\"\nlib = \"lib.y\"\n");
    let columns = "";
    let values = "";
    for i in 0..96 {
        columns += "column" + i as str + ": long, ";
        values += "column" + i as str + ": " + i as str + ", "
    }
    mk(file, "type Row = { " + columns + "a: long, b: long };\n"
        + "type Link = { row: Row, next: Link? };\ntype Report = { first: Link, last: Row };\n"
        + "def report() -> Report { let row: Row = { " + values + "a: 3, b: 11 }; "
        + "return { first: { row, next: none }, last: row } }\n");
    mk(app + "/y.toml", "[package]\nname = \"app\"\n[bin]\napp = \"main.y\"\n[dependencies]\ndep = { path = \"../dep\" }\n");
    mk(app + "/main.y", "import dep;\ndef sum(r: dep.Report) -> long { r.first.row.a + r.last.a }\n"
        + "def other(n: long) -> long { n + 2 }\nprintln(other(sum(dep.report())));\n");
    let cold = yb(cc, app, ["--build-plan"]);
    yt.check("large recursive signature", cold.code == 0, cold.out);
    if cold.code != 0 { return }
    runs("original nested fields", "8", bin, []);
    edit(file, "a: long, b: long", "b: long, a: long");
    let changed = yb(cc, app, ["--build-plan"]);
    let bytes = yt.bytes_of(bin);
    let clean = yb(cc, app, ["--no-cache"]);
    yt.check("imported layout invalidates the right function", changed.code == 0 && clean.code == 0 &&
        changed.out.contains("app functions ir 1/2") && bytes == yt.bytes_of(bin), changed.out + clean.out);
    if changed.code == 0 && clean.code == 0 { runs("new nested fields", "8", bin, []) }

    // An unchanged signature can still require new call-site copies.
    // The private method must not shift the summary for either export.
    mk(file, "export { Pair, pick, write };\ntype Pair = value { a: long, b: long }\n"
        + "def internal(p: Pair) -> long { p.a }\ndef write(p: Pair) -> long { p.a++; p.a }\n"
        + "def pick(p: Pair) -> long { p.b }\n");
    mk(app + "/main.y", "import dep;\ndef use(p: dep.Pair) -> long { dep.write(p) + dep.pick(p) + p.a }\n"
        + "def stable(x: long) -> long { x + 1 }\nprintln(stable(use({ a: 4, b: 7 })))\n");
    def verify(label: str, want: str) -> void {
        let check = in_dir(cc, app, ["check"]);
        let inc = yb(cc, app, ["--build-plan"]);
        let got = yt.bytes_of(bin);
        let full = yb(cc, app, ["--no-cache"]);
        yt.check(label, check.code == 0 && inc.code == 0 && full.code == 0 &&
            got == yt.bytes_of(bin), check.out + inc.out + full.out);
        if inc.code == 0 && full.code == 0 { runs(label + " output", want, bin, []) }
    }
    verify("borrow from imported reader", "17");
    edit(file, "{ p.b }", "{ p.a = 10; p.a }");
    verify("imported write restores snapshot", "20");
    edit(file, "{ p.a = 10; p.a }", "{ p.a }");
    verify("restored imported reader", "14");
}

def project_workflow() -> void {
    let app = D + "/hello";
    let cc = ycc_bin();
    let prefs = D + "/prefs";
    def invoke(args: [str]) -> yt.Res {
        let c = yt.raw_cmd([cc] + args);
        c.env = ["XDG_CONFIG_HOME=" + prefs];
        c.cwd = app;
        c.timeout = 30;
        yt.run(c)
    }
    let init = in_dir(cc, D, ["init", "hello"]);
    let manifest = app + "/y.toml";
    let main = app + "/src/main.y";
    let original = yt.read(manifest);
    yt.check("init creates a runnable project", init.code == 0 && original.contains("name = \"hello\"") &&
        fs.exists(app + "/.gitignore") && invoke(["run"]).out == "Hello, world!\n", init.out);
    let raw = "let x=argv()[1];println(x);\n";
    mk(main, raw);
    yt.check("init refuses existing files", invoke(["init"]).code != 0 && yt.read(main) == raw, "");
    mk(app + "/vendor/x.y", raw);
    mk(app + "/build/x.y", raw);
    yt.check("fmt operates on project sources only", invoke(["fmt", "--check"]).code != 0 &&
        invoke(["fmt"]).code == 0 && yt.read(main) != raw && yt.read(app + "/vendor/x.y") == raw &&
        yt.read(app + "/build/x.y") == raw && invoke(["fmt", "--check"]).code == 0, "");
    yt.check("run forwards program arguments", invoke(["run", "--", "-r"]).out == "-r\n", "");
    let personal = invoke(["config", "set", "diagnostics.format", "rich"]);
    yt.check("personal settings never touch the manifest", personal.code == 0 && yt.read(manifest) == original &&
        invoke(["config", "get", "diagnostics.format"]).out == "rich\n" &&
        invoke(["config", "-p", "set", "diagnostics.format", "compact"]).code != 0, personal.err);
    let user = prefs + "/ycc/config.toml";
    let before = yt.read(user);
    let custom = original + "\n[build]\noptimize = 'speed'  # keep this\n";
    mk(manifest, custom);
    let set = invoke(["config", "set", "build.optimize", "size"]);
    let saved = yt.read(manifest);
    yt.check("project overrides preserve comments and other settings", set.code == 0 &&
        saved == custom.replace("'speed'", "\"size\"") && yt.read(user) == before, saved);
    yt.check("invalid overrides leave files intact", invoke(["config", "set", "build.optimize", "fast"]).code != 0 &&
        yt.read(manifest) == saved, "");
    yt.check("reset restores defaults", invoke(["config", "reset", "build.optimize"]).code == 0 &&
        invoke(["config", "get", "build.optimize"]).out == "speed\n" && !yt.read(manifest).contains("optimize ="), "");
    let unchanged = yt.read(manifest);
    let targets = invoke(["config", "set", "build.target", "linux,win"]);
    let arches = invoke(["config", "set", "build.arch", "x64,aarch64"]);
    let multi = yt.read(manifest);
    yt.check("platform settings round-trip as TOML arrays", targets.code == 0 && arches.code == 0 &&
        multi.contains("target = [") && multi.contains("arch = [") &&
        invoke(["config", "get", "build.target"]).out == "linux,win\n" &&
        invoke(["config", "get", "build.arch"]).out == "x64,aarch64\n", targets.err + arches.err + multi);
    yt.check("invalid platform sets leave settings intact",
        invoke(["config", "set", "build.arch", "x64,x64"]).code != 0 &&
        invoke(["config", "set", "build.target", "win,unknown"]).code != 0 &&
        yt.read(manifest) == multi, yt.read(manifest));
    yt.check("reset both platform sets", invoke(["config", "reset", "build.target"]).code == 0 &&
        invoke(["config", "reset", "build.arch"]).code == 0 && !yt.read(manifest).contains("target =") &&
        !yt.read(manifest).contains("arch ="), yt.read(manifest));
    mk(manifest, unchanged);
    let quiet = invoke(["build", "-q"]);
    let stats = invoke(["build", "-s"]);
    yt.check("quiet and breakdown on a cached build", quiet.code == 0 && quiet.err == "" &&
        stats.code == 0 && stats.err.contains("Fresh hello") && stats.err.contains("src/main.y") &&
        stats.err.contains("runtime + overhead"), stats.err);
    mk(manifest, original.replace("src/main.y", "missing.y"));
    let missing = invoke(["check", "-c"]);
    yt.check("missing target points to its manifest entry", missing.code == 1 &&
        missing.err.contains("y.toml:5:1") && missing.err.contains("cannot read file 'missing.y'"), missing.err);
    mk(manifest, original + "\n[diagnostics]\nformat = \"rich\"\n");
    let bad = invoke(["check", "--diagnostics=json"]);
    yt.check("misplaced settings have located manifest diagnostics", bad.code == 1 &&
        bad.err.contains("ycc config -u") && bad.err.contains("\"file\":\"y.toml\""), bad.err)
}

def cases() -> [yt.Case] {
    let s = "pkg";
    [yt.case_of(s, "standalone cache", in_work(standalone_cache)), yt.case_of(s, "image cache", in_work(image_cache)),
     yt.case_of(s, "function cache", in_work(function_cache)),
     yt.case_of(s, "imported shapes", in_work(imported_shapes)),
     yt.case_of(s, "project workflow", in_work(project_workflow)),
     yt.case_of(s, "platform sets", in_work(platform_sets)),
     yt.case_of(s, "std cache", in_work(std_cache)), yt.case_of(s, "diamond", in_work(diamond)), yt.case_of(s, "recursive", in_work(recursive)),
     yt.case_of(s, "optional", in_work(optional_fields)), yt.case_of(s, "enums", in_work(enum_cases)), yt.case_of(s, "operators", in_work(operators)), yt.case_of(s, "check", in_work(project_check)),
     yt.case_of(s, "inside", in_work(inside)),
     yt.case_of(s, "public names", in_work(public_names)),
     yt.case_of(s, "selected names", in_work(selected_names)),
     yt.case_of(s, "wide", in_work(wide)), yt.case_of(s, "manifest", in_work(manifests)),
     yt.case_of(s, "windows", in_work(windows_build)), yt.case_of(s, "optimization", in_work(optimization_goals)),
     yt.case_of(s, "graph", in_work(graph)), yt.case_of(s, "y_ names", in_work(y_names)),
     yt.case_of(s, "git", in_work(git)), yt.case_of(s, "lifetime cache", in_work(lifetime_cache)),
     yt.case_of(s, "qualified types", in_work(qualified_types)),
     yt.case_of(s, "transitive methods", in_work(transitive_methods)),
     yt.case_of(s, "named arguments", in_work(named_arguments)),
     yt.case_of(s, "manifest memory mode", in_work(project_gc)), yt.case_of(s, "obfuscation", in_work(project_obfuscation))]
};

export { cases };
