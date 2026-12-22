// Command-line entry point for the same whole-document formatter as the LSP.
import fmt from "./lsp/fmt.y";
import fs;
import io;

def format_one(file: str, check: bool) -> bool {
    let input: str? = none;
    if file == "-" {
        if let some(data) = io.bytes_option(fs.read_all(fs.from_fd(0))) { input = some(from_bytes(data)) }
    } else { input = io.text_option(fs.read_text(file)) }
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
    if file == "-" { return io.succeeded(fs.write_all(fs.from_fd(1), bytes(result!))) }
    if result! == input! { return true }
    if io.succeeded(fs.write_text(file, result!)) { return true }
    eprint("ycc fmt: cannot write " + file + "\n");
    false
}

def format_path(file: str, check: bool) -> bool {
    if file != "-" && fs.is_dir(file, false) {
        let entries = io.strings_option(fs.list_dir(file));
        if entries == none { eprint("ycc fmt: cannot list " + file + "\n"); return false }
        let clean = true;
        for name in entries! {
            if name.starts_with(".") || name in ["node_modules", "_check"] { continue }
            let child = file + "/" + name;
            let bits = io.count_option(fs.mode(child, false));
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
    region { ok = format_one(file, check); }
    ok
}

def format_main(args: [str]) -> long {
    let check = false;
    let files: [str] = [];
    for arg in args {
        if arg == "--check" { check = true }
        else if arg == "--help" || arg == "-h" {
            println("Usage: ycc fmt [--check] FILE|DIR...\nFormat in place, or use - for stdin and stdout. --check lists changed paths without writing.");
            return 0
        } else if arg.starts_with("-") && arg != "-" {
            eprint("ycc fmt: unknown option " + arg + "\n"); return 1
        } else { files += arg }
    }
    if len(files) == 0 { files += "-" }
    let code = 0;
    for file in files { if !format_path(file, check) { code = 1 } }
    code
}

export { format_main };
