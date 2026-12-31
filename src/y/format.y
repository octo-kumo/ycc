// Command-line entry point for the same whole-document formatter as the LSP.
import fmt from "./lsp/fmt.y";
import fs;
import io;
import pkg from "./pkg.y";

let fmt_seen = 0;
let fmt_changed = 0;
let fmt_project = false;
let fmt_excluded: [str] = [];

def format_one(file: str, check: bool) -> bool {
    let input: str? = none;
    if file == "-" {
        if let some(data) = (match (fs.read_all(fs.from_fd(0))) { { value: v } => some(v), { error: _ } => none }) { input = some(from_bytes(data)) }
    } else { input = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none }) }
    if input == none { eprint("ycc fmt: cannot read " + file + "\n"); return false }
    let result = fmt.fmt(input!);
    if result == none {
        eprint("ycc fmt: cannot safely format " + file + " (lexical error or meta block)\n");
        return false
    }
    if check {
        if result! != input! { println(file); return false }
        return true
    }
    if file == "-" { return (match (fs.write_all(fs.from_fd(1), bytes(result!))) { { value: _ } => true, { error: _ } => false }) }
    if result! == input! { return true }
    if (match (fs.write_text(file, result!)) { { value: _ } => true, { error: _ } => false }) { fmt_changed++; return true }
    eprint("ycc fmt: cannot write " + file + "\n");
    false
}

def format_path(file: str, check: bool) -> bool {
    if file != "-" && fs.is_dir(file, false) {
        let entries = (match (fs.list_dir(file)) { { value: v } => some(v), { error: _ } => none });
        if entries == none { eprint("ycc fmt: cannot list " + file + "\n"); return false }
        let clean = true;
        for name in entries! {
            if name.starts_with(".") || name in ["node_modules", "_check"] { continue }
            let child = file + "/" + name;
            if fmt_project && (name == "build" || name == "vendor" || pkg.pk_clean(child) in fmt_excluded) { continue }
            let bits = (match (fs.mode(child, false)) { { value: v } => some(v), { error: _ } => none });
            if bits == none { clean = false; continue }
            let mode = bits!;
            let kind = mode & 0o170000;
            if kind == 0o040000 || (kind == 0o100000 && name.ends_with(".y")) {
                if !self(child, check) { clean = false }
            }
        }
        return clean
    }
    let ok = false;
    fmt_seen++;
    region { ok = format_one(file, check); }
    ok
}

def format_main(args: [str]) -> long {
    let check = false;
    let quiet = false;
    let files: [str] = [];
    for arg in args {
        if arg == "--check" { check = true }
        else if arg == "-q" || arg == "--quiet" { quiet = true }
        else if arg == "--help" || arg == "-h" {
            println("Usage: ycc fmt [--check] [-q] [FILE|DIR...]\nFormat the project in place, or use - for stdin and stdout. --check lists changed paths without writing.");
            return 0
        } else if arg.starts_with("-") && arg != "-" {
            eprint("ycc fmt: unknown option " + arg + "\n"); return 1
        } else { files += arg }
    }
    if !len(files) {
        let m = pkg.pk_manifest(".");
        for dep in m.deps {
            if dep.path != "" { fmt_excluded += pkg.pk_clean(dep.path) }
        }
        fmt_project = true;
        files += "."
    }
    let code = 0;
    for file in files { if !format_path(file, check) { code = 1 } }
    if fmt_project && !check && !quiet && !code { eprintln("  Formatted ", fmt_changed, " of ", fmt_seen, " files") }
    code
}

export { format_main };
