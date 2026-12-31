import hard from "./harden.y";
// pkg.y -- packages: what `ycc build` builds (ycc.y build_project). A

import hostos from "./host_linux.y";
// For its alias Cursor.
import tags from "./tags.y";
import lexer from "./lexer.y";
// For NameIx, the name index the dependency graph looks names up in.
import parser from "./parser.y";
import fs;
import io;
import crypto;
import process;
import source_diag from "./source_diag.y";

type PkEnt = { tab: str, n: long, key: str, line: long, k: long, s: str, keys: [str], items: [str] };
type PkDep = { name: str, path: str, git: str, rev: str };
type PkBin = { name: str, path: str };
type PkMan = { file: str, name: str, lib: str, roots: [str], bins: [PkBin], deps: [PkDep], subsystem: str, gc: str, harden: str,
    build: {str => str},
    defines: [str], web: [str],
    obf: str, obf_seed: str, obf_map: str };
type PkPin = { commit: str, tree: str };
type PkLock = { name: str, git: str, rev: str, pin: PkPin };
type PkNode = { name: str, dir: str, lib: str, roots: [str], deps: [str], git: str, rev: str, pin: PkPin };
type PkDecl = { name: str, src: str, by: str, dep: PkDep, fdir: str };
type PkSt = { root: str, rdir: str, decls: [PkDecl], didx: NameIx, done: NameIx, stack: [str], nodes: [PkNode], lock: [PkLock], locked: bool, offline: bool };
type PkGraph = { dir: str, name: str, lib: str, roots: [str], bins: [PkBin], deps: [str], pkgs: [PkNode], subsystem: str, gc: str, harden: str,
    defines: [str], web: [str],
    obf: str, obf_seed: str, obf_map: str };
// A git dependency's checkout and the commit it holds (pk_git_dir); a
// hash being computed (pk_hash_new).
type PkGit = { dir: str, pin: PkPin };
type PkHash = { a: long, b: long };

def pk_die(msg: str) -> void {
    // The TOML readers pass a file:line: prefix through their shared helpers.
    let end = index_of(msg, ".toml:");
    if end >= 0 {
        let file = msg[:end + 5];
        let rest = msg[end + 6:];
        let sep = index_of(rest, ": ");
        if sep > 0 {
            if let some(line) = rest[:sep] to long {
                source_diag.diagnostic_fatal("Y106", rest[sep + 2:], "error: " + msg, file, line, 1)
            }
        }
        source_diag.diagnostic_fatal("Y106", trim(rest), "error: " + msg, file, 1, 1)
    }
    source_diag.diagnostic_fatal("Y106", msg, "error: " + msg)
};

def pk_has(xs: [str], s: str) -> bool {
    let found = false;
    let i = 0;
    while (!found && i < len(xs)) {
        let x: str = xs[i];
        found = x == s;
        i++;
    };
    found
};

def pk_nostrs() -> [str] {
    let xs: [str] = [];
    xs
};

// ── paths and files ─────────────────────────────────────────────────────

// `path` without `.` segments, and with each `..` taking the segment
// before it away (lexically: a symlink is not followed).
def pk_clean(path: str) -> str {
    let abs = path[:1] == "/";
    let parts = split(path, "/");
    let out: [str] = [];
    parts.foreach((e) => {
        let s: str = e;
        if (s == "" || s == ".") {
        } else if (s == "..") {
            let n = len(out);
            if (n > 0 && out[n - 1] != "..") {
                out = out[:n - 1];
            } else if (!abs) {
                out += s;
            }
        } else {
            out += s;
        };
    });
    let r = join(out, "/");
    if (abs) { "/" + r } else if (len(r) == 0) { "." } else { r }
};

// `p` (a manifest's path) as seen from the manifest's directory `dir`.
def pk_join(dir: str, p: str) -> str {
    if (p[:1] == "/") { pk_clean(p) } else { pk_clean(dir + "/" + p) }
};

def pk_dir_of(path: str) -> str {
    let i = last_index_of(path, "/");
    if (i < 0) { "." } else if (i == 0) { "/" } else { path[:i] }
};

def pk_is_dir(path: str) -> bool {
    // openat(AT_FDCWD, path, O_DIRECTORY)
    let fd = syscall(hostos.nr(257), -100, path, if (hostos.is_arm()) { 16384 } else { 65536 }, 0);
    if (fd >= 0) { syscall(hostos.nr(3), fd); true } else { false }
};

def pk_is_file(path: str) -> bool {
    let fd = syscall(hostos.nr(257), -100, path, 0, 0);
    if (fd >= 0) { syscall(hostos.nr(3), fd); !pk_is_dir(path) } else { false }
};

def pk_mkdir(path: str) -> void {
    hostos.mkdir(path, 493);
    if (!pk_is_dir(path)) { pk_die("cannot create directory '" + path + "'"); }
};

// ── the manifest: a TOML subset ─────────────────────────────────────────

def pk_peek(cur: Cursor) -> str {
    let s = cur.s;
    let p = cur.p;
    s[p:p + 1]
};

def pk_skip(cur: Cursor) -> void {
    let s = cur.s;
    let p = cur.p;
    while (p < len(s) && (s[p] == 32 || s[p] == 9)) {
        p = p + 1;
    };
    cur.p = p;
    p
};

def pk_keych(c: long) -> bool {
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9') || c == '_' || c == '-'
};

// A bare key: letters, digits, `_` and `-`.
def pk_is_key(s: str) -> bool {
    let ok = len(s) > 0;
    let i = 0;
    while (ok && i < len(s)) {
        ok = pk_keych(s[i]);
        i++;
    };
    ok
};

// A Y identifier: what a package's name must be (`import name;`).
def pk_is_ident(s: str) -> bool {
    let ok = pk_is_key(s) && index_of(s, "-") < 0;
    if (ok) {
        let c = s[0];
        ok = c < '0' || c > '9';
    }
    ok
};

// The lexer's keywords: a package so named could not be used, as `let.f()`
// does not parse.
def pk_is_kw(s: str) -> bool {
    s in ["let", "const", "def", "if", "else", "while"]
    || s == "for" || s == "foreach" || s == "in" || s == "return" || s == "true" || s == "false"
};

// The line up to its comment (a `#` outside a string).
def pk_uncomment(line: str) -> str {
    let q = "";
    let end = len(line);
    for i in 0..end {
        let c = line[i:i + 1];
        if (len(q) > 0) {
            if (c == "\\" && q == "\"") {
                i++;
            } else if (c == q) {
                q = "";
            }
        } else if (c == "\"" || c == "'") {
            q = c;
        } else if (c == "#") {
            end = i;
        }
    };
    line[:end]
};

def pk_qstr(cur: Cursor, at: str) -> str {
    pk_skip(cur);
    let s = cur.s;
    let p = cur.p;
    let q = s[p:p + 1];
    let out: [str] = [];
    if (q != "\"" && q != "'") {
        pk_die(at + "expected a string");
    }
    p = p + 1;
    let go = true;
    while (go) {
        if (p >= len(s)) {
            pk_die(at + "unterminated string");
            go = false;
        } else {
            let c = s[p:p + 1];
            if (c == q) {
                go = false;
            } else if (c == "\\" && q == "\"") {
                let e = s[p + 1:p + 2];
                if (e == "n") {
                    out += "\n";
                } else if (e == "t") {
                    out += "\t";
                } else if (e == "\\" || e == "\"") {
                    out += e;
                } else {
                    pk_die(at + "unknown escape '\\" + e + "' in a string");
                };
                p = p + 1;
            } else {
                out += c;
            };
            p = p + 1;
        };
    };
    cur.p = p;
    join(out, "")
};

def pk_array(cur: Cursor, at: str) -> [str] {
    cur.p = cur.p + 1;
    let out: [str] = [];
    while (true) {
        pk_skip(cur);
        if (pk_peek(cur) == "]") {
            cur.p = cur.p + 1;
            break;
        } else {
            out += pk_qstr(cur, at);
            pk_skip(cur);
            let c = pk_peek(cur);
            if (c == ",") {
                cur.p = cur.p + 1;
            } else if (c == "]") {
                cur.p = cur.p + 1;
                break;
            } else {
                pk_die(at + "expected ',' or ']' in an array");
                break;
            };
        };
    };
    out
};

def pk_bare(cur: Cursor, at: str) -> str {
    pk_skip(cur);
    let s = cur.s;
    let p = cur.p;
    while (p < len(s) && pk_keych(s[p])) {
        p = p + 1;
    };
    let key = s[cur.p:p];
    if (len(key) == 0) { pk_die(at + "expected a key"); }
    cur.p = p;
    key
};

def pk_itable(cur: Cursor, at: str) -> { keys: [str], vals: [str] } {
    cur.p = cur.p + 1;
    let keys: [str] = [];
    let vals: [str] = [];
    pk_skip(cur);
    let go = true;
    if (pk_peek(cur) == "}") {
        cur.p = cur.p + 1;
        go = false;
    }
    while (go) {
        let key = pk_bare(cur, at);
        pk_skip(cur);
        if (pk_peek(cur) != "=") { pk_die(at + "expected '=' after '" + key + "'"); }
        cur.p = cur.p + 1;
        if (pk_has(keys, key)) { pk_die(at + "duplicate key '" + key + "'"); }
        keys += key;
        vals += pk_qstr(cur, at);
        pk_skip(cur);
        let c = pk_peek(cur);
        if (c == ",") {
            cur.p = cur.p + 1;
        } else if (c == "}") {
            cur.p = cur.p + 1;
            go = false;
        } else {
            pk_die(at + "expected ',' or '}' in an inline table");
            go = false;
        };
    };
    { keys: keys, vals: vals }
};

// ── [web]: the page's keys ─────────────────────────────────
// Every value is a string or an array of strings; arrays are joined with
// \x1f, the one byte a path or argument cannot contain.  env and defines are
// inline tables, stored as NAME=VALUE pairs joined the same way.  The driver
// reads these back with pk_web_get, so one spelling reaches the page, the
// bundle and the build key.

def pk_web_keys() -> [str] {
    ["title", "id", "start", "canvas", "zoom", "smooth", "console", "persist",
     "files", "args", "url_args", "env", "stack", "pause_hidden", "single",
     "template", "defines"]
};

// A --web=stack / [web] stack size: bytes with an optional K or M suffix, or
// -1 when the text is not one.  64K to 256M, the range S1 fixes.
def pk_web_size(s: str) -> long {
    let mult = 1;
    let t = s;
    if (len(t) > 0) {
        let last = t[len(t) - 1];
        if (last == 75 || last == 107) { mult = 1024; t = t[0:len(t) - 1]; }
        else if (last == 77 || last == 109) { mult = 1048576; t = t[0:len(t) - 1]; };
    };
    let v = t to long;
    if (v == none || v! <= 0) { -1 } else {
        let b = v! * mult;
        if (b < 65536 || b > 268435456) { -1 } else { b }
    }
};

// The names in a joined value ("" is the empty list).
def pk_web_items(v: str) -> [str] {
    let out: [str] = [];
    if (len(v) > 0) {
        foreach (e in split(v, "\x1f")) {
            if (len(e) > 0) { out += e; };
        };
    };
    out
};

def pk_web_clean(p: str) -> str {
    let q = p;
    while (q[:2] == "./") { q = q[2:]; };
    q
};

def pk_web_path_ok(p: str) -> bool {
    let ok = len(p) > 0 && p[:1] != "/";
    let parts = split(pk_web_clean(p), "/");
    foreach (e in parts) {
        let s: str = e;
        if (s == "" || s == "." || s == "..") { ok = false; };
    };
    ok
};

// Why `key = value` is not a [web] entry ("" when it is one).  The caller
// supplies the `y.toml:N: ` or `ycc: --web: ` prefix, so one rule serves both.
def pk_web_problem(key: str, value: str) -> str {
    let out = "";
    if (!pk_has(pk_web_keys(), key)) {
        out = "unknown key '" + key + "' in [web]";
    } else if (key == "start") {
        if (!(value in ["auto", "click"])) { out = "'start' wants \"auto\" or \"click\", got '" + value + "'"; };
    } else if (key == "canvas") {
        if (!(value in ["fixed", "fit"])) { out = "'canvas' wants \"fixed\" or \"fit\", got '" + value + "'"; };
    } else if (key == "console") {
        if (!(value in ["auto", "show", "hide"])) { out = "'console' wants \"auto\", \"show\" or \"hide\", got '" + value + "'"; };
    } else if (key == "persist") {
        if (!(value in ["home", "none"])) { out = "'persist' wants \"home\" or \"none\", got '" + value + "'"; };
    } else if (key == "zoom") {
        if (!(value in ["auto", "1", "2", "3", "4", "5", "6", "7", "8"])) {
            out = "'zoom' wants \"auto\" or \"1\" to \"8\", got '" + value + "'";
        };
    } else if (key == "smooth" || key == "url_args" || key == "pause_hidden" || key == "single") {
        if (!(value in ["true", "false"])) { out = "'" + key + "' wants \"true\" or \"false\", got '" + value + "'"; };
    } else if (key == "stack") {
        if (pk_web_size(value) < 0) { out = "'stack' wants a byte size from 64K to 256M (a K or M suffix is allowed), got '" + value + "'"; };
    } else if (key == "files") {
        foreach (p in pk_web_items(value)) {
            if (!pk_web_path_ok(p)) { out = "'files' has a path outside the package: '" + p + "'"; };
        };
    } else if (key == "args") {
        foreach (a in pk_web_items(value)) {
            if (index_of(a, "\x1f") >= 0 || index_of(a, "\n") >= 0) { out = "'args' has a control character"; };
        };
    } else if (key == "env" || key == "defines") {
        if (value != "") { out = "'" + key + "' must be an inline table in y.toml"; };
    };
    out
};

// The entry's KEY=VALUE text (env and defines become one joined value).
def pk_web_ent(e: PkEnt, at: str) -> [str] {
    let key = e.key;
    if (!pk_has(pk_web_keys(), key)) { pk_die(at + "unknown key '" + key + "' in [web]"); };
    if (key == "env" || key == "defines") {
        if (e.k != K.t) { pk_die(at + "'" + key + "' must be an inline table of strings"); };
        let pairs: [str] = [];
        let i = 0;
        while (i < len(e.keys)) {
            let k = e.keys[i];
            let v = e.items[i];
            if (key == "defines" && !pk_is_ident(k)) { pk_die(at + "define name '" + k + "' is not an identifier"); };
            if (len(k) == 0 || index_of(k, "=") >= 0 || index_of(k, "\x1f") >= 0
                || index_of(v, "\x1f") >= 0 || index_of(v, "\n") >= 0) {
                pk_die(at + "bad " + key + " entry '" + k + "'");
            };
            pairs += k + "=" + v;
            i++;
        };
        [key + "=" + join(pairs, "\x1f")]
    } else {
        let value = "";
        if (e.k == K.s) {
            value = e.s;
        } else if (e.k == K.a) {
            let items: [str] = [];
            foreach (it in e.items) {
                if (len(it) == 0) { pk_die(at + "'" + key + "' has an empty item"); };
                if (index_of(it, "\x1f") >= 0) { pk_die(at + "'" + key + "' has a control character"); };
                items += it;
            };
            value = join(items, "\x1f");
        } else {
            pk_die(at + "'" + key + "' must be a string or an array of strings");
        };
        let p = pk_web_problem(key, value);
        if (p != "") { pk_die(at + p); };
        [key + "=" + value]
    }
};

// The value of `key` in a [web] list, or none.
def pk_web_get(web: [str], key: str) -> str? {
    let out: str? = none;
    foreach (e in web) {
        let eq = index_of(e, "=");
        if (eq > 0 && e[:eq] == key) { out = some(e[eq + 1:]); };
    };
    out
};

// `web` with `key` set to `value` (replacing the first spelling).
def pk_web_set(web: [str], key: str, value: str) -> [str] {
    let out: [str] = [];
    let hit = false;
    foreach (e in web) {
        let eq = index_of(e, "=");
        if (eq > 0 && e[:eq] == key) { out += key + "=" + value; hit = true; }
        else { out += e; };
    };
    if (!hit) { out += key + "=" + value; };
    out
};

// The manifest's [web], then each command-line --web in order.
def pk_web_merge(base: [str], over: [str]) -> [str] {
    let out: [str] = [];
    foreach (e in base) { out += e; };
    foreach (e in over) {
        let eq = index_of(e, "=");
        if (eq > 0) { out = pk_web_set(out, e[:eq], e[eq + 1:]); };
    };
    out
};

def pk_count(xs: [str], s: str) -> long {
    let n = 0;
    xs.foreach((e) => {
        let x: str = e;
        if (x == s) { n++; }
    });
    n
};

// The entries of TOML text `text` (from file `path`, for the messages).
def pk_toml(text: str, path: str) -> [PkEnt] {
    let out: [PkEnt] = [];
    let lines = split(text, "\n");
    let tab = "";
    let n = -1;
    let arrs: [str] = [];
    let tabs: [str] = [];
    let seen: [str] = [];
    lines.foreach((el, i) => {
        let ln = i + 1;
        let at = path + ":" + ln as str + ": ";
        let line = trim(pk_uncomment(el));
        let e = { tab: tab, n: n, key: "", line: ln, k: K.h, s: "", keys: pk_nostrs(), items: pk_nostrs() };
        if (len(line) == 0) {
        } else if (line[:1] == "[") {
            let w = 1;
            if (line[:2] == "[[") { w = 2; }
            let close = "]";
            if (w == 2) { close = "]]"; }
            if (len(line) < 2 * w || line[len(line) - w:] != close) {
                pk_die(at + "expected '" + close + "' after the table name");
            }
            tab = trim(line[w:len(line) - w]);
            if (!pk_is_key(tab)) { pk_die(at + "bad table name '" + tab + "'"); }
            if (w == 2) {
                n = pk_count(arrs, tab);
                arrs += tab;
            } else {
                if (pk_has(tabs, tab)) { pk_die(at + "table [" + tab + "] appears twice"); }
                tabs += tab;
                n = -1;
            };
            e.tab = tab;
            e.n = n;
            out += e;
        } else {
            let eq = index_of(line, "=");
            if (eq < 0) { pk_die(at + "expected 'key = value'"); }
            let key = trim(line[:eq]);
            if (!pk_is_key(key)) { pk_die(at + "bad key '" + key + "'"); }
            let id = tab + "\n" + n as str + "\n" + key;
            if (pk_has(seen, id)) { pk_die(at + "duplicate key '" + key + "'"); }
            seen += id;
            let cur = { s: trim(line[eq + 1:]), p: 0 };
            e.key = key;
            let c = pk_peek(cur);
            if (c == "[") {
                e.k = K.a;
                e.items = pk_array(cur, at);
            } else if (c == "{") {
                e.k = K.t;
                let t = pk_itable(cur, at);
                e.keys = t.keys;
                e.items = t.vals;
            } else if (c == "\"" || c == "'") {
                e.k = K.s;
                e.s = pk_qstr(cur, at);
            } else {
                pk_die(at + "expected a string, an array or an inline table after '='");
            };
            pk_skip(cur);
            if (cur.p < len(cur.s)) { pk_die(at + "unexpected text after the value"); }
            out += e;
        };
    });
    out
};

// TOML text for the string `s`.
def pk_tq(s: str) -> str {
    let t = join(split(s, "\\"), "\\\\");
    t = join(split(t, "\""), "\\\"");
    t = join(split(t, "\n"), "\\n");
    "\"" + join(split(t, "\t"), "\\t") + "\""
};

def pk_want_str(e: PkEnt, at: str) -> str {
    if (e.k != K.s) { pk_die(at + "'" + e.key + "' must be a string"); }
    e.s
};

// The manifest in directory `dir`.
def pk_manifest(dir: str, checking: bool = false) -> PkMan {
    let file = pk_join(dir, "y.toml");
    let txt = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none });
    if (txt == none) { pk_die("cannot read '" + file + "'"); }
    pk_manifest_text(unwrap(txt), file, if checking { dir } else { "" })
};

def pk_build_choices(key: str) -> [str] {
    if key == "target" { return ["host", "linux", "win", "web", "kernel", "macos"] }
    if key == "arch" { return ["auto", "x64", "aarch64"] }
    if key == "optimize" { return ["speed", "size"] }
    if key == "warnings" { return ["default", "none", "extra", "heap", "all"] }
    if key == "debug" { return ["false", "true"] };
    []
}

// "auto" follows the target, including wasm32 for web. Resolve "host"
// against the running compiler in the driver, not while reading a manifest.
def pk_build_compatible(target: str, arch: str) -> bool {
    if arch == "auto" { return true }
    if target == "web" { return false }
    if target == "macos" { return arch == "aarch64" }
    if target == "win" || target == "kernel" { return arch == "x64" }
    true
}

// Keep the existing string-valued defaults map. Platform choices are closed
// vocabularies without commas; the order in the manifest is the build order.
def pk_build_value(e: PkEnt, at: str) -> str {
    let choices = pk_build_choices(e.key);
    if !len(choices) { pk_die(at + "unknown key '" + e.key + "' in [build]") }
    let values = if e.k == K.a && (e.key == "target" || e.key == "arch") {
        e.items
    } else { [pk_want_str(e, at)] };
    if !len(values) { pk_die(at + e.key + " must not be empty") }
    let seen: [str] = [];
    for v in values {
        if !(v in choices) { pk_die(at + e.key + " must be one of: " + join(choices, ", ")) }
        if v in seen { pk_die(at + "duplicate " + e.key + " '" + v + "'") }
        seen += v;
    }
    join(seen, ",")
}

def pk_manifest_text(text: str, file: str, check_dir: str = "") -> PkMan {
    let ents = pk_toml(text, file);
    let bins: [PkBin] = [];
    let deps: [PkDep] = [];
    let m: PkMan = { file: file, name: "", lib: "", roots: pk_nostrs(), bins: bins, deps: deps, subsystem: "", gc: "", harden: "",
        defines: pk_nostrs(), web: pk_nostrs(), build: {},
        obf: "", obf_seed: "", obf_map: "" };
    ents.foreach((e) => {
        let at = file + ":" + e.line as str + ": ";
        if check_dir != "" && e.k != K.h && (e.tab == "bin" || (e.tab == "package" && e.key == "lib")) {
            let src = pk_join(check_dir, pk_want_str(e, at));
            if !fs.exists(src) { pk_die(at + "cannot read file '" + src + "'") }
        }
        let tab = e.tab;
        if (e.n >= 0) {
            pk_die(at + "[[" + tab + "]] has no place in a manifest");
        } else if (e.k == K.h) {
            if tab in ["diagnostics", "output", "editor"] {
                pk_die(at + "[" + tab + "] is personal; use ycc config -u instead")
            }
            if !(tab in ["package", "bin", "dependencies", "defines", "web", "build"]) {
                pk_die(at + "unknown table [" + tab + "]");
            }
        } else if (tab == "package") {
            pk_man_package(m, e, at);
        } else if tab == "build" {
            m.build[e.key] = pk_build_value(e, at);
        } else if (tab == "bin") {
            let bn = e.key;
            if (bn == "obj" || bn == "git") {
                pk_die(at + "'" + bn + "' cannot name a bin: build/" + bn + " is ycc's own");
            }
            m.bins += { name: bn, path: pk_want_str(e, at) };
        } else if (tab == "dependencies") {
            m.deps += pk_man_dep(e, at);
        } else if (tab == "defines") {
            // A name the meta pass sees as YCC.defines: string values only, and
            // the name must be the spelling -D accepts (S15).
            if (!pk_is_ident(e.key)) { pk_die(at + "define name '" + e.key + "' is not an identifier"); }
            m.defines += e.key + "=" + pk_want_str(e, at);
        } else if (tab == "web") {
            // S13: the page's keys; the driver merges them with --web.
            m.web += pk_web_ent(e, at);
        } else {
            pk_die(at + "'" + e.key + "' is outside any table");
        };
    });
    if (len(m.name) == 0) { pk_die(file + ": [package] has no name"); }
    let target = m.build["target"] ?? "linux";
    let arch = m.build["arch"] ?? "auto";
    let compatible = false;
    let arches = split(arch, ",");
    for t in split(target, ",") {
        for a in arches {
            if !pk_build_compatible(t, a) { continue }
            compatible = true;
            if t == "macos" && (m.build["debug"] ?? "") == "true" {
                pk_die(file + ": debug is unavailable for macos")
            }
        }
    }
    if !compatible { pk_die(file + ": incompatible build target " + target + " and architecture " + arch) }
    m
};

def pk_man_package(m: PkMan, e: PkEnt, at: str) -> void {
    let key = e.key;
    if (key == "name") {
        let nm = pk_want_str(e, at);
        if (!pk_is_ident(nm)) { pk_die(at + "package name '" + nm + "' is not an identifier"); }
        if (pk_is_kw(nm)) { pk_die(at + "package name '" + nm + "' is a keyword"); }
        m.name = nm;
    } else if (key == "lib") {
        m.lib = pk_want_str(e, at);
    } else if (key == "src") {
        if (e.k != K.a) { pk_die(at + "'src' must be an array of strings"); }
        m.roots = e.items;
    } else if (key == "subsystem") {
        // what a Windows image is: "console" (the default) or "gui" (a GUI program with no console)
        let v = pk_want_str(e, at);
        if (v != "console" && v != "gui") { pk_die(at + "subsystem must be \"console\" or \"gui\", got '" + v + "'"); }
        m.subsystem = v;
    } else if (key == "harden") {
        m.harden = pk_want_str(e, at);
        hard.parse(m.harden);
    } else if (key == "gc") {
        let mode = pk_want_str(e, at);
        if (mode != "never" && mode != "auto" && mode != "always" && mode != "stress" && mode != "poison") {
            pk_die(at + "gc must be \"never\", \"auto\", \"always\", \"stress\" or \"poison\"");
        };
        m.gc = mode;
    } else if (key == "obfuscate") {
        m.obf = pk_want_str(e, at);
    } else if (key == "obfuscate_seed") {
        m.obf_seed = pk_want_str(e, at);
    } else if (key == "obfuscate_map") {
        m.obf_map = pk_want_str(e, at);
    } else if (key in ["version", "description", "license", "authors"]) {
    } else {
        pk_die(at + "unknown key '" + key + "' in [package]");
    };
};

def pk_man_dep(e: PkEnt, at: str) -> PkDep {
    let nm = e.key;
    if (!pk_is_ident(nm)) { pk_die(at + "dependency name '" + nm + "' is not an identifier"); }
    if (pk_is_kw(nm)) { pk_die(at + "dependency name '" + nm + "' is a keyword"); }
    let d = { name: nm, path: "", git: "", rev: "" };
    let ks = e.keys;
    let vs = e.items;
    ks.foreach((e, i) => {
        let k: str = e;
        let v: str = vs[i];
        if (k == "path") {
            d.path = v;
        } else if (k == "git") {
            d.git = v;
        } else if (k == "rev") {
            d.rev = v;
        } else {
            pk_die(at + "unknown key '" + k + "' in dependency '" + nm + "'");
        };
    });
    if (e.k != K.t || (len(d.path) == 0 && len(d.git) == 0)) {
        pk_die(at + "dependency '" + nm + "' must be { path = \"...\" } or { git = \"...\", rev = \"...\" }");
    } else if (len(d.path) > 0 && len(d.git) > 0) {
        pk_die(at + "dependency '" + nm + "' has both a path and a git");
    } else if (len(d.rev) > 0 && len(d.git) == 0) {
        pk_die(at + "dependency '" + nm + "' has a rev but no git");
    }
    d
};

// ── the dependency graph ────────────────────────────────────────────────

// Where a dependency comes from, as the messages show it.
def pk_src(d: PkDep, fdir: str) -> str {
    if (len(d.git) > 0) {
        if (len(d.rev) > 0) { d.git + " " + d.rev } else { d.git }
    } else {
        pk_join(fdir, d.path)
    }
};

def pk_dep_names(ds: [PkDep]) -> [str] {
    let out: [str] = [];
    ds.foreach((d) => {
        out += d.name;
    });
    out
};

def pk_roots(dir: str, roots: [str]) -> [str] {
    let out: [str] = [];
    roots.foreach((e) => {
        out += pk_join(dir, e);
    });
    out
};

// The project in directory `dir`: its manifest, and every package it
// depends on (fetched when they are git ones; y.lock updated).
def pk_load(dir: str, locked: bool, offline: bool, checking: bool = false) -> PkGraph {
    let m = pk_manifest(dir, checking);
    let decls: [PkDecl] = [];
    let nodes: [PkNode] = [];
    let st = { root: m.name, rdir: dir, decls: decls, didx: parser.nameix_new(len(decls) * 4 + 16), done: parser.nameix_new(64), stack: [m.name], nodes: nodes, lock: pk_lock_read(dir), locked: locked, offline: offline };
    let ds = m.deps;
    let i = 0;
    while (i < len(ds)) {
        let d = ds[i];
        st.decls += { name: d.name, src: pk_src(d, dir), by: m.name, dep: d, fdir: dir };
        parser.nameix_put(st.didx, d.name, len(st.decls) - 1);
        i++;
    };
    i = 0;
    while (i < len(ds)) {
        pk_visit(st, ds[i], m.name, dir);
        i++;
    };
    let roots = pk_roots(dir, m.roots);
    let lib = "";
    if (len(m.lib) > 0) {
        lib = pk_join(dir, m.lib);
        st.nodes += { name: m.name, dir: dir, lib: lib, roots: roots, deps: pk_dep_names(ds), git: "", rev: "", pin: pk_empty_pin() };
    }
    if (!locked && !offline && !checking) { pk_lock_write(dir, st.nodes); };
    let bins: [PkBin] = [];
    let mb = m.bins;
    i = 0;
    while (i < len(mb)) {
        let b = mb[i];
        bins += { name: b.name, path: pk_join(dir, b.path) };
        i++;
    };
    { dir: dir, name: m.name, lib: lib, roots: roots, bins: bins, deps: pk_dep_names(ds), pkgs: st.nodes, subsystem: m.subsystem, gc: m.gc, harden: m.harden,
        defines: m.defines, web: m.web,
        obf: m.obf, obf_seed: m.obf_seed, obf_map: m.obf_map }
};

// Dependency `d0` of package `by` (whose manifest is in `fdir0`), and
// then the packages it depends on.
def pk_visit(st: PkSt, d0: PkDep, by: str, fdir0: str) -> void {
    let d = d0;
    let fdir = fdir0;
    let src = pk_src(d, fdir);
    let ds = st.decls;
    let k = parser.nameix_get(st.didx, d.name);
    if (k >= 0) {
        let e = ds[k];
        if (e.src != src) {
            if (e.by == st.root) {
                d = e.dep;
                fdir = e.fdir;
            } else {
                pk_die("package '" + d.name + "' comes from two places: " + e.src + " (for " + e.by + ") and " + src + " (for " + by + ")");
            };
        }
    } else {
        // The new decl's index is the length BEFORE the push. Reading it after
        // would be one too many, and the next lookup would index past the end.
        let at = len(ds);
        st.decls += { name: d.name, src: src, by: by, dep: d, fdir: fdir };
        parser.nameix_put(st.didx, d.name, at);
    };
    // `stack` is the chain being visited, so its scan IS the cycle check, and
    // its length is the depth -- small, and it is what the message prints.
    if (pk_has(st.stack, d.name)) {
        pk_die("dependency cycle: " + join(st.stack, " -> ") + " -> " + d.name);
    } else if (parser.nameix_get(st.done, d.name) < 0) {
        let at: PkGit = len(d.git) > 0 ? pk_git_dir(st, d) : { dir: pk_join(fdir, d.path), pin: pk_empty_pin() };
        let m = pk_manifest(at.dir);
        if (m.name != d.name) {
            pk_die("dependency '" + d.name + "' (" + pk_src(d, fdir) + ") is package '" + m.name + "'");
        } else if (len(m.lib) == 0) {
            pk_die("package '" + m.name + "' (" + pk_src(d, fdir) + ") has no lib to import");
        }
        st.stack += d.name;
        let mds = m.deps;
        mds.foreach((e) => {
            pk_visit(st, e, m.name, at.dir);
        });
        let stk = st.stack;
        st.stack = stk[:len(stk) - 1];
        parser.nameix_put(st.done, d.name, 1);
        st.nodes += { name: m.name, dir: at.dir, lib: pk_join(at.dir, m.lib), roots: pk_roots(at.dir, m.roots), deps: pk_dep_names(mds), git: d.git, rev: d.rev, pin: at.pin };
    }
};

// ── git dependencies ────────────────────────────────────────────────────

// What a y.lock tree digest starts with. v1 ended names in the digit 0.
const PK_TREE = "sha256-v2:";

def pk_empty_pin() -> PkPin { { commit: "", tree: "" } };

def pk_verify_tree(name: str, dir: str, tree: str, checkout: bool) -> void {
    if (pk_tree(dir, checkout) != tree) {
        pk_die("Git dependency '" + name + "' does not match its locked tree at '" + dir + "'");
    };
};

def pk_git_dir(st: PkSt, d: PkDep) -> PkGit {
    let pin = pk_lock_find(st.lock, d);
    if (st.locked || st.offline) {
        if (pin.commit == "") { pk_die("Git dependency '" + d.name + "' has no matching pin in y.lock"); };
        if (pin.tree == "") { pk_die("Git dependency '" + d.name + "' has no current tree identity in y.lock; run ycc build online to refresh it"); };
    };
    let vdir = pk_join(st.rdir, "vendor/" + d.name);
    let have_vendor = fs.exists(vdir, false);
    if (have_vendor && pin.tree != "") {
        pk_verify_tree(d.name, vdir, pin.tree, false);
        return { dir: vdir, pin: pin };
    };
    let base = pk_join(st.rdir, "build/git");
    let cdir = base + "/" + d.name + "-" + pin.commit;
    if (pin.tree != "" && fs.exists(cdir, false)) {
        pk_verify_tree(d.name, cdir, pin.tree, true);
        return { dir: cdir, pin: pin };
    };
    if (st.offline) { pk_die("Git dependency '" + d.name + "' is unavailable offline"); };
    let fetched = pk_fetch(d, base, pin);
    if (have_vendor) {
        pk_verify_tree(d.name, vdir, fetched.pin.tree, false);
        return { dir: vdir, pin: fetched.pin };
    };
    fetched
};

// `s` quoted for sh.
def pk_q(s: str) -> str {
    "'" + join(split(s, "'"), "'\\''") + "'"
};

def pk_fetch(d: PkDep, base: str, pin: PkPin) -> PkGit {
    if ((fs.make_dirs(base) is Err<io.Error>)) { pk_die("cannot create '" + base + "'"); };
    // Keep staging on the destination filesystem so publishing is a rename.
    let tmp = base + "/" + d.name + ".tmp." + pk_temp_suffix();
    if ((fs.make_dir(tmp, 448) is Err<io.Error>)) { pk_die("cannot create '" + tmp + "'"); };
    let want = if (pin.commit == "") { d.rev } else { pin.commit };
    let cmd = "git -c core.autocrlf=false clone --quiet -- " + pk_q(d.git) + " " + pk_q(tmp) + " && cd " + pk_q(tmp);
    if (want != "") {
        cmd += " && git -c core.autocrlf=false -c advice.detachedHead=false checkout --quiet --detach " + pk_q(want);
    };
    cmd += " && git rev-parse HEAD > .git/ycc-commit";
    eprint("fetching " + d.name + " (" + d.git + ")\n");
    let commit = "";
    if (process.succeeded(process.run(process.shell(cmd)))) {
        if let some(text) = (match (fs.read_text(tmp + "/.git/ycc-commit")) { { value: v } => some(v), { error: _ } => none }) { commit = trim(text); };
    };
    let tree = "";
    if (pk_commit_ok(commit) && (pin.commit == "" || pin.commit == commit)) { tree = pk_tree(tmp, true); };
    if (tree == "" || (pin.tree != "" && pin.tree != tree)) {
        process.run(process.shell("rm -rf -- " + pk_q(tmp)));
        pk_die("fetching '" + d.name + "' from " + d.git + " failed");
    };
    let dest = base + "/" + d.name + "-" + commit;
    if ((fs.rename(tmp, dest) is Err<io.Error>)) {
        process.run(process.shell("rm -rf -- " + pk_q(tmp)));
        pk_verify_tree(d.name, dest, tree, true);
    };
    { dir: dest, pin: { commit: commit, tree: tree } }
};

def pk_temp_suffix() -> str {
    syscall(hostos.nr(39)) as str + "." + clock_us() as str
};

// Publish a complete file without exposing a partial lock or object.
def pk_publish(path: str, data: str) -> bool {
    let temp = path + ".tmp." + pk_temp_suffix();
    let file = match fs.create_new(temp) { { value: v } => some(v), { error: _ } => none };
    if (file == none) { return false; };
    let written = (match (fs.write_all(file!, bytes(data))) { { value: _ } => true, { error: _ } => false });
    let closed = fs.close(file!) is Ok<void>;
    if (written && closed && (fs.rename(temp, path) is Ok<void>)) { return true; };
    fs.remove_file(temp);
    false
};

// Each frame is SHA-256(previous digest || tag || data). A name's data ends in
// NUL, which no name contains. File data is framed in 64 KiB chunks regardless
// of short reads.
def pk_tree_frame(state: [byte], tag: str, data: [byte]) -> void {
    region {
        let frame: [byte] = [];
        frame += state;
        frame += bytes(tag);
        frame += data;
        let digest = crypto.sha256(frame);
        for i in 0..32 { state[i] = digest[i]; };
    }
};

def pk_tree_file(state: [byte], path: str) -> bool {
    let file = match fs.open(path) { { value: v } => some(v), { error: _ } => none };
    if (file == none) { return false; };
    let fd = file!;
    let buf: [byte] = [0; 65536];
    let used = 0;
    while (true) {
        let n = fs.read_into(fd, buf, used, len(buf) - used);
        if (n <= 0) {
            let ok = fs.close(fd) is Ok<void> && n == 0;
            if (ok && used > 0) { region { pk_tree_frame(state, "B", buf[:used]); } };
            return ok;
        };
        used += n;
        if (used == len(buf)) {
            pk_tree_frame(state, "B", buf);
            used = 0;
        };
    };
    false
};

def pk_tree_dir(state: [byte], path: str, checkout: bool) -> bool {
    region {
        let names = (match (fs.list_dir(path)) { { value: v } => some(v), { error: _ } => none });
        if (names == none) { return false; };
        foreach (name in names !) {
            if (checkout && name == ".git") { continue; };
            region {
                let entry = path + "/" + name;
                let bits = (match (fs.mode(entry, false)) { { value: v } => some(v), { error: _ } => none });
                if (bits == none) { return false; };
                let mode = bits!;
                let kind = mode & 61440;
                if (kind == 16384) {
                    pk_tree_frame(state, "D", bytes(name + "\x00"));
                    if (!self(state, entry, false)) { return false; };
                } else if (kind == 32768) {
                    let tag = if ((mode & 64) != 0) { "X" } else { "F" };
                    pk_tree_frame(state, tag, bytes(name + "\x00"));
                    if (!pk_tree_file(state, entry)) { return false; };
                } else {
                    return false;
                };
                pk_tree_frame(state, "E", []);
            }
        };
    };
    true
};

def pk_tree(dir: str, checkout: bool) -> str {
    if (!fs.is_dir(dir, false)) { return ""; };
    let state = crypto.sha256(bytes("ycc package tree v2"));
    if (!pk_tree_dir(state, dir, checkout)) { return ""; };
    PK_TREE + crypto.hex(state)
};

// ── y.lock ──────────────────────────────────────────────────────────────

def pk_lock_read(dir: str) -> [PkLock] {
    let out: [PkLock] = [];
    let file = pk_join(dir, "y.lock");
    let txt = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none });
    if (txt != none) {
        (pk_toml(unwrap(txt), file)).foreach((e) => {
            if (e.tab == "package" && e.n >= 0) {
                while (len(out) <= e.n) {
                    out += { name: "", git: "", rev: "", pin: pk_empty_pin() };
                };
                let lk = out[e.n];
                let key = e.key;
                if (e.k != K.s) {
                } else if (key == "name") {
                    lk.name = e.s;
                } else if (key == "git") {
                    lk.git = e.s;
                } else if (key == "rev") {
                    lk.rev = e.s;
                } else if (key == "commit") {
                    let pin = lk.pin;
                    pin.commit = e.s;
                } else if (key == "tree") {
                    let pin = lk.pin;
                    pin.tree = e.s;
                }
            }
        });
    }
    out
};

def pk_commit_ok(commit: str) -> bool {
    if (len(commit) != 40 && len(commit) != 64) { return false; };
    pk_hex_ok(commit)
};

def pk_hex_ok(text: str) -> bool {
    for i in 0..len(text) {
        let c = text[i];
        if (!(c >= 48 && c <= 57) && !(c >= 97 && c <= 102)) { return false; };
    };
    true
};

// The commit y.lock pins `d` to ("" when it pins none: the entry must
// match its git and rev too).
def pk_lock_find(locks: [PkLock], d: PkDep) -> PkPin {
    let out = pk_empty_pin();
    locks.foreach((lk) => {
        let pin = lk.pin;
        if (lk.name == d.name && lk.git == d.git && lk.rev == d.rev && pk_commit_ok(pin.commit)) {
            let identity = pin.tree;
            let old = identity.starts_with("sha256-v1:");
            if (identity != "" && (len(identity) != 74 || !(old || identity.starts_with(PK_TREE)) || !pk_hex_ok(identity[10:]))) {
                pk_die("Git dependency '" + d.name + "' has an invalid tree identity in y.lock");
            };
            // The commit still pins an old digest's entry: the next online
            // build fetches it again and records the current digest.
            out = { commit: pin.commit, tree: old ? "" : identity };
        }
    });
    out
};

// y.lock for the git packages among `nodes` (written only when that
// changes it; never for a project without any).
def pk_lock_write(dir: str, nodes: [PkNode]) -> void {
    let out: [str] = [];
    out += "# y.lock -- written by `ycc build`: the commit each git dependency\n";
    out += "# resolved to. Delete an entry to move it to its rev again.\n";
    let any = false;
    nodes.foreach((p) => {
        let pin = p.pin;
        if (len(p.git) > 0 && len(pin.commit) > 0) {
            out += "\n[[package]]\nname = " + pk_tq(p.name) + "\ngit = " + pk_tq(p.git) + "\nrev = " + pk_tq(p.rev) + "\ncommit = " + pk_tq(pin.commit) + "\ntree = " + pk_tq(pin.tree) + "\n";
            any = true;
        }
    });
    if (any) {
        let text = join(out, "");
        let file = pk_join(dir, "y.lock");
        let old = (match (fs.read_text(file)) { { value: v } => some(v), { error: _ } => none });
        let same = false;
        if (old != none) { same = unwrap(old) == text; }
        if (!same && !pk_publish(file, text)) { pk_die("writing '" + file + "' failed"); }
    }
};

// ── ycc vendor ──────────────────────────────────────────────────────────

def pk_vendor(dir: str, locked: bool, offline: bool) -> void {
    let ps = pk_load(dir, locked, offline).pkgs;
    let n = 0;
    ps.foreach((p) => {
        if (len(p.git) > 0) {
            let vd = pk_join(dir, "vendor/" + p.name);
            if (p.dir != vd) {
                let tmp = vd + ".tmp." + pk_temp_suffix();
                let pin = p.pin;
                if ((fs.make_dirs(pk_join(dir, "vendor")) is Err<io.Error>) || (fs.make_dir(tmp, 448) is Err<io.Error>)) {
                    pk_die("vendoring '" + p.name + "' failed");
                };
                let copy = "cp -pPR " + pk_q(p.dir + "/.") + " " + pk_q(tmp) + " && rm -rf -- " + pk_q(tmp + "/.git");
                let copied = process.succeeded(process.run(process.shell(copy)));
                if (!copied || pk_tree(tmp, false) != pin.tree) {
                    process.run(process.shell("rm -rf -- " + pk_q(tmp)));
                    pk_die("vendoring '" + p.name + "' failed");
                };
                if ((fs.rename(tmp, vd) is Err<io.Error>)) {
                    process.run(process.shell("rm -rf -- " + pk_q(tmp)));
                    pk_verify_tree(p.name, vd, pin.tree, false);
                };
            }
            eprint("vendored " + p.name + " (" + vd + ")\n");
            n++;
        }
    });
    if (n == 0) { eprint("nothing to vendor: no git dependencies\n"); }
};

// ── hashing (the object cache's keys) ───────────────────────────────────
// Two lanes, each a polynomial hash of the input's 4-byte words modulo a
// prime near 2^31 (so a lane times 2^32 plus a word stays below 2^63).

def pk_hash_new() -> PkHash {
    { a: 1, b: 7 }
};

def pk_mix(h: PkHash, x: long) -> void {
    h.a = (h.a * 4294967296 + x) % 2147483647;
    h.b = (h.b * 4294967296 + x) % 2147483629;
};

def pk_hash_str(h: PkHash, s: str) -> void {
    let n = len(s);
    pk_mix(h, n);
    let i = 0;
    while (i + 4 <= n) {
        pk_mix(h, s[i] + s[i + 1] * 256 + s[i + 2] * 65536 + s[i + 3] * 16777216);
        i += 4;
    };
    let x = 0;
    let m = 1;
    while (i < n) {
        x += s[i] * m;
        m *= 256;
        i++;
    };
    pk_mix(h, x);
};

def pk_hash_text(h: PkHash) -> str {
    h.a as str + "-" + h.b as str
};

// This compiler, as a hash of its own binary: an object another ycc
// wrote is no hit.
def pk_self_id() -> str {
    // Read the running image, not a replacement installed at the same path.
    // Stream it in aligned blocks instead of allocating a second std pack.
    let exe = hostos.is_windows() ? hostos.exe_path() : "/proc/self/exe";
    let file = match fs.open(exe) { { value: v } => some(v), { error: _ } => none };
    let err = "cannot read the compiler's own binary (" + exe + ")";
    if file == none { pk_die(err) }
    let f = file!;
    let buf = io.buffer(65536);
    let h = pk_hash_new();
    let n = 0;
    while true {
        let got = f.read_into(buf, n, len(buf) - n);
        if got < 0 { pk_die(err) }
        n += got;
        if n == len(buf) || got == 0 {
            // pk_hash_str's little-endian words. The buffer never resizes;
            // only complete words are loaded through this pointer.
            let words: *u32 = ptr_from(ptr_addr(&buf[0]));
            for i in 0..n / 4 { pk_mix(h, *(words + i) as long) }
            for i in (n / 4) * 4..n { pk_mix(h, buf[i]) }
            if got == 0 { pk_mix(h, n); break }
            n = 0;
        }
    }
    f.close();
    pk_hash_text(h)
};

export { pk_manifest, pk_roots, pk_load, pk_vendor, pk_publish, pk_join, pk_dir_of, pk_clean, pk_mkdir, pk_has, pk_hash_new, pk_mix,
    pk_manifest_text, pk_build_choices, pk_build_compatible, pk_toml, pk_tq, pk_uncomment, pk_is_ident, pk_is_key, pk_is_kw, pk_want_str, PkEnt,
    pk_hash_str, pk_hash_text, pk_self_id, pk_web_keys, pk_web_size, pk_web_items, pk_web_problem,
    pk_web_get, pk_web_set, pk_web_merge, PkNode, PkHash };
