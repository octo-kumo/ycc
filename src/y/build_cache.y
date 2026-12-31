// Standalone compilations share one replaceable slot per source and target.
// Never execute a cache supplied by the source directory on `ycc run`.
import fs;
import io;
import env;
import pkg from "./pkg.y";

export { standalone_slot, manage, clean_project };

def cache_root() -> str {
    let base = env.get("XDG_CACHE_HOME") ?? "";
    if !base.starts_with("/") {
        let home = env.get("HOME") ?? "";
        if !home.starts_with("/") { return "" }
        base = home + "/.cache";
    }
    base + "/ycc/images"
};

def standalone_slot(file: str, target: str, arch: str) -> str {
    let dir = cache_root();
    if dir == "" || fs.make_dirs(dir, 0o700) is Err<io.Error> { return "" }
    let h = pkg.pk_hash_new();
    if !file.starts_with("/") {
        let cwd = match env.cwd() { { value: v } => v, { error: _ } => "" };
        if cwd == "" { return "" }
        pkg.pk_hash_str(h, cwd);
    }
    pkg.pk_hash_str(h, file);
    pkg.pk_hash_str(h, target);
    pkg.pk_hash_str(h, arch);
    dir + "/" + pkg.pk_hash_text(h) + ".yi"
};

def cache_scan(dir: str, project: bool, prune: bool) -> long {
    let count = 0;
    let total = 0;
    if dir != "" && fs.exists(dir, false) {
        if !fs.is_dir(dir, false) { eprint("error: not a cache directory: " + dir + "\n"); return 1 }
        let names: [str] = [];
        match fs.list_dir(dir) {
            { value: v } => { names = v; },
            { error: _ } => { eprint("error: cannot list " + dir + "\n"); return 1; }
        };
        for name in names {
            let sidecar = name.ends_with(".yr") || name.ends_with(".yf") || (project && name == "units.ym");
            if !name.ends_with(".yi") && !sidecar && !(project && (name.ends_with(".yo") || name.ends_with(".ye"))) { continue }
            let file = dir + "/" + name;
            if prune {
                if fs.remove_file(file) is Err<io.Error> { eprint("error: cannot remove " + file + "\n"); return 1 }
            } else {
                total += match fs.size(file) { { value: v } => v, { error: _ } => 0 };
            }
            if !sidecar { count++ }
        }
    }
    if !prune { print(count as str + (count == 1 ? " image, " : " images, ") + total as str + " bytes\n") }
    0
};

def manage(args: [str]) -> long {
    if len(args) != 1 || !(args[0] in ["stats", "prune"]) { eprint("usage: ycc cache stats|prune\n"); return 1 }
    cache_scan(cache_root(), false, args[0] == "prune")
};

def clean_project(args: [str]) -> long {
    if len(args) > 1 { eprint("usage: ycc clean [DIR]\n"); return 1 }
    let dir = len(args) == 0 ? "." : args[0];
    if !fs.is_file(pkg.pk_join(dir, "y.toml")) { eprint("error: no y.toml in " + dir + "\n"); return 1 }
    let build = pkg.pk_join(dir, "build");
    if !fs.is_dir(build, false) { return 0 }
    // Only visit known compiler output directories, never arbitrary subtrees.
    for sub in ["", "/linux-aarch64", "/win", "/kernel", "/web", "/macos",
        "/linux-x64", "/win-x64", "/kernel-x64", "/web-wasm32", "/macos-aarch64"] {
        if fs.is_dir(build + sub, false) && cache_scan(build + sub + "/obj", true, true) != 0 { return 1 }
    }
    0
};
