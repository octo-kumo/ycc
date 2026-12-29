// Run from the checkout root. Only bootstrap-update supplies a verified C file to install.
import std.crypto;
import std.fs;
import std.json;
import modules;

def manifest() -> str {
    let paths: [str] = []
    for dir in ["src/y", "src/y/lsp"] {
        let { value: files } = fs.list_dir(dir) else { eprintln("cannot list ", dir); exit(1) }
        for name in files { if name.ends_with(".y") { paths += dir + "/" + name } }
    }
    for name in modules.CG_LIBS { paths += "src/y/std/" + name + ".y" }
    let hashes: { str => str } = {}
    for file in paths {
        let { value: data } = fs.read(file) else { eprintln("cannot read ", file); exit(1) }
        hashes[file] = crypto.hex(crypto.sha256(data))
    }
    json.pretty(json.encode(hashes), 2, true) + "\n"
}

def sync_file(file: str, data: str, check: bool) -> void {
    if let { value: current } = fs.read_text(file) { if current == data { return } }
    if check {
        eprintln(file, " is missing or stale; run make bootstrap-update and include both bootstrap files")
        exit(1)
    }
    if let { error: e } = fs.write_text(file, data) { eprintln(e.operation, " ", file, ": ", e.code); exit(1) }
}

let args = argv()[1:]
let check = len(args) > 0 && args[0] == "--check"
if check { args.shift() }
if len(args) > 1 || (!check && !len(args)) || (len(args) && args[0].starts_with("-")) {
    eprintln("usage: update.y --check [GENERATED.c] | update.y GENERATED.c"); exit(2)
}
if len(args) {
    let { value: seed } = fs.read_text(args[0]) else { eprintln("cannot read ", args[0]); exit(1) }
    sync_file("bootstrap/ycc.c", seed, check)
}
sync_file("bootstrap/sources.json", manifest(), check)
