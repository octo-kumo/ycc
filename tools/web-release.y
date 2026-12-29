// web-release.y — build the browser release assets.
//
// usage: ./ycc run --gc=auto tools/web-release.y -- YCC OUTDIR VERSION
//
// OUTDIR/ycc.wasm    the compiler as a wasm module, with its std pack
// OUTDIR/ycc-web.js  the same compiler, the embedding runtime (src/web/embed.js)
//                    and the examples (examples/play/index.json), as one script
//
// GitHub answers a release download without CORS headers, so a page cannot fetch
// one. It can load a script from anywhere, which is why this asset is a script:
// it hands everything to `yccRelease`, a function the page defines first.
import std.env;
import std.fs;
import std.io;
import std.json;
import std.path;
import std.process;
import std.regex;
import std.zlib;

const FORMAT = 1;
const USAGE = "usage: web-release.y YCC OUTDIR VERSION\n";
const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

// ── small helpers ───────────────────────────────────────────────────────

def die(msg: str) -> void {
    eprintln(msg);
    exit(1);
};

def slurp_bytes(path: str) -> [byte] {
    match fs.read(path) {
        { value: data } => { return data; },
        { error: e } => {
            die("web-release: cannot read " + path + ": " + e.operation + " (" + (e.code as str) + ")");
        }
    };
    []
};

def slurp_text(path: str) -> str {
    from_bytes(slurp_bytes(path))
};

def write_bytes(path: str, data: [byte]) -> void {
    if let { error: e } = fs.write(path, data) {
        die("web-release: cannot write " + path + ": " + e.operation + " (" + (e.code as str) + ")");
    };
};

def remove_file(path: str) -> void {
    if let { error: e } = fs.remove_file(path) {
        die("web-release: cannot remove " + path + ": " + e.operation + " (" + (e.code as str) + ")");
    };
};

def make_dir(path: str) -> void {
    if let { error: e } = fs.make_dirs(path) {
        die("web-release: cannot create " + path + ": " + e.operation + " (" + (e.code as str) + ")");
    };
};

def checked_run(program: str, args: [str]) -> void {
    match process.command(program, args).run() {
        { value: status } => {
            if (status.code != 0) {
                eprintln("web-release: " + program + " " + join(args, " ") + ": exit " + (status.code as str));
                exit(1);
            };
        },
        { error: e } => {
            eprintln("web-release: cannot run " + program + ": " + e.operation + " (" + (e.code as str) + ")");
            exit(1);
        }
    };
};

def must_regex(pattern: str) -> regex.Re {
    match regex.compile(pattern) {
        { value: re } => { return re; },
        { error: e } => {
            die("web-release: bad pattern: " + e.message);
        }
    };
    self(pattern)
};

// ── wasm and encoding ───────────────────────────────────────────────────

// Unsigned LEB128.
def uleb(n: long) -> [byte] {
    let out: [byte] = [];
    let v = n;
    while true {
        let low = v & 127;
        v = v >>> 7;
        if (v == 0) {
            out += low as byte;
            return out;
        };
        out += (low | 128) as byte;
    };
    out
};

// The std pack as the module's last section: ycc finds it from the end of the file.
def append_pack(module: [byte], pack: [byte]) -> void {
    let name = bytes("ypack");
    let prefix = uleb(len(name));
    module += 0 as byte;
    module += uleb(len(prefix) + len(name) + len(pack));
    module += prefix;
    module += name;
    module += pack;
};

// RFC 4648 base64 without allocating a new string per group.
def b64_encode(data: [byte]) -> str {
    let n = len(data);
    if (n == 0) { return ""; };
    let out = io.buffer(4 * ((n + 2) / 3));
    let i = 0;
    let o = 0;
    while (i + 3 <= n) {
        let v = (data[i] as long) * 65536 + (data[i + 1] as long) * 256 + (data[i + 2] as long);
        out[o] = B64[(v >> 18) & 63];
        out[o + 1] = B64[(v >> 12) & 63];
        out[o + 2] = B64[(v >> 6) & 63];
        out[o + 3] = B64[v & 63];
        i += 3;
        o += 4;
    };
    let rem = n - i;
    if (rem == 1) {
        let v = (data[i] as long) << 16;
        out[o] = B64[(v >> 18) & 63];
        out[o + 1] = B64[(v >> 12) & 63];
        out[o + 2] = 61;
        out[o + 3] = 61;
    } else if (rem == 2) {
        let v = (data[i] as long) * 65536 + (data[i + 1] as long) * 256;
        out[o] = B64[(v >> 18) & 63];
        out[o + 1] = B64[(v >> 12) & 63];
        out[o + 2] = B64[(v >> 6) & 63];
        out[o + 3] = 61;
    };
    from_bytes(out)
};

def gzip_b64(data: [byte]) -> str {
    b64_encode(zlib.gzip(data, 24))
};

// ── classic script linker ───────────────────────────────────────────────

type Linker = {
    web: str,
    import_re: regex.Re,
    export_re: regex.Re,
    strip_re: regex.Re,
    left_re: regex.Re,
    as_re: regex.Re,
    done: [str],
    parts: [str]
};

def visit(linker: Linker, file: str, path_stack: [str]) -> void {
    if (file in path_stack) {
        die("web-release: import cycle: " + join(path_stack + [file], " -> "));
    };
    if (file in linker.done) { return; };
    let text = slurp_text(path.join(linker.web, file));
    for m in linker.import_re.find(text) {
        let dep = m.group(2) ?? "";
        self(linker, dep, path_stack + [file]);
    };
    let linked = linker.import_re.replace_with(text, (m: regex.Match) => {
        let names = linker.as_re.replace(m.group(1) ?? "", ":");
        "const {" + names + "} = M['" + (m.group(2) ?? "") + "'];\n"
    });
    let names: [str] = [];
    for m in linker.export_re.find(linked) {
        names += m.group(1) ?? "";
    };
    linked = linker.strip_re.replace(linked, "");
    if let some(left) = linker.left_re.search(linked) {
        die("web-release: " + file + ": cannot link '" + left.text + "'");
    };
    linker.done += file;
    linker.parts += "M['" + file + "'] = (() => {\n" + linked + "\nreturn { " + join(names, ", ") + " };\n})();\n";
};

// The module `entry` and what it imports as one classic script defining `name`.
def link(root: str, entry: str, name: str) -> str {
    let linker: Linker = {
        web: path.join(root, "src/web"),
        import_re: must_regex("(?m)^import\\s*\\{([^}]*)\\}\\s*from\\s*'\\./([\\w.]+)';\\n"),
        export_re: must_regex("(?m)^export (?:async )?(?:const|let|function|class) (\\w+)"),
        strip_re: must_regex("(?m)^export (?=(?:async )?(?:const|let|function|class) )"),
        left_re: must_regex("(?m)^(?:import|export)\\b[^\\n]*"),
        as_re: must_regex("\\bas\\b"),
        done: [],
        parts: []
    };
    visit(linker, entry, []);
    "var " + name + " = (() => {\n'use strict';\nconst M = {};\n" +
    join(linker.parts, "") + "return M['" + entry + "'];\n})();\n"
};

// ── examples ────────────────────────────────────────────────────────────

def parse_json(text: str, what: str) -> json.Val {
    match json.parse(text) {
        { value: v } => { return v; },
        { error: e } => {
            die("web-release: " + what + ": invalid JSON at " + (e.start as str) + ": " + e.message);
        }
    };
    json.nul()
};

def build_examples(root: str) -> json.Val {
    let index_path = path.join(path.join(root, "examples/play"), "index.json");
    let doc = parse_json(slurp_text(index_path), "examples/play/index.json");
    let entries = match json.as_arr(doc) {
        some(a) => a,
        none => { die("web-release: examples/play/index.json is not an array"); json.arr() }
    };
    let out = json.arr();
    for ex in entries {
        let obj = match json.as_obj(ex) {
            some(m) => m,
            none => { die("web-release: example entry is not an object"); json.obj() }
        };
        let files_val = match obj["files"] {
            some(v) => v,
            none => { die("web-release: example has no files"); json.nul() }
        };
        let file_arr = match json.as_arr(files_val) {
            some(a) => a,
            none => { die("web-release: example files is not an array"); json.arr() }
        };
        if (len(file_arr) == 0) { die("web-release: example has no files"); };
        let files = json.obj();
        let first = "";
        for fv in file_arr {
            let f = match json.as_str(fv) {
                some(s) => s,
                none => { die("web-release: example file is not a string"); "" }
            };
            let base = path.basename(f);
            if (first == "") { first = base; };
            let content = slurp_text(path.join(path.join(root, "examples"), f));
            files[base] = json.str(content);
        };
        let next = json.obj();
        let had_main = false;
        let had_files = false;
        foreach (k in keys(obj)) {
            if (k == "files") {
                next[k] = json.object(files);
                had_files = true;
            } else if (k == "main") {
                next[k] = json.str(first);
                had_main = true;
            } else {
                next[k] = obj[k]!;
            };
        };
        if (!had_main) { next["main"] = json.str(first); };
        if (!had_files) { next["files"] = json.object(files); };
        out += json.object(next);
    };
    json.array(out)
};

// ── entry point ─────────────────────────────────────────────────────────

def script_root(cwd: str, program: str) -> str {
    let absolute = if program.starts_with("/") { program } else { path.join(cwd, program) };
    path.dirname(path.dirname(absolute))
};

def main(args: [str]) -> long {
    if (len(args) >= 2 && (args[1] == "-h" || args[1] == "--help")) {
        print(USAGE);
        return 0;
    };
    if (len(args) != 4) {
        eprint(USAGE);
        return 2;
    };
    let cwd = match env.cwd() {
        { value: p } => p,
        { error: e } => { die("web-release: cannot get cwd: " + e.operation); "/" }
    };
    let ycc = args[1];
    let out_arg = args[2];
    let version = args[3];
    let root = script_root(cwd, args[0]);
    let out = if out_arg.starts_with("/") { out_arg } else { path.join(cwd, out_arg) };
    let wasm = out + "/ycc.wasm";
    let pack = out + "/std.pack.tmp";

    make_dir(out);
    if let { error: e } = env.chdir(root) {
        eprintln("web-release: cannot enter " + root + ": " + e.operation);
        return 1;
    };
    checked_run(ycc, [
        "-D", "YCC_VERSION=" + version,
        "--target=web", "--emit=wasm", "--gc=never",
        "-o", wasm, "src/y/ycc.y"
        ]);
    checked_run(ycc, ["--std-pack", pack]);
    let module = slurp_bytes(wasm);
    append_pack(module, slurp_bytes(pack));
    remove_file(pack);
    write_bytes(wasm, module);

    let embed_text = slurp_text(path.join(root, "src/web/embed.js"));
    let linked_embed = link(root, "embed.js", "Yweb");
    let examples_text = json.stringify(build_examples(root));
    let protocol_match = must_regex("PROTOCOL = (\\d+)").search(embed_text);
    if (protocol_match == none) {
        die("web-release: no PROTOCOL in src/web/embed.js");
    };
    let protocol = match((protocol_match!.group(1) ?? "") to long) {
        some(n) => n,
        none => { die("web-release: bad PROTOCOL in src/web/embed.js"); 0 }
    };
    let files = json.obj();
    files["ycc.wasm"] = json.str(gzip_b64(module));
    files["embed.js"] = json.str(gzip_b64(bytes(linked_embed)));
    files["examples.json"] = json.str(gzip_b64(bytes(examples_text)));
    let release = json.obj();
    release["format"] = json.num(FORMAT);
    release["protocol"] = json.num(protocol);
    release["version"] = json.str(version);
    release["files"] = json.object(files);
    let script = "/* ycc " + version + " for web pages: tools/web-release.y, src/web/embed.js */\n";
    script += "yccRelease(" + json.stringify(json.object(release)) + ");\n";
    write_bytes(out + "/ycc-web.js", bytes(script));
    println("ycc.wasm " + (len(module) as str) + " bytes, ycc-web.js " + (len(script) as str) + " bytes");
    0
};

region { exit(main(argv())); }
