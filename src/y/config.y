// Project and presentation settings have disjoint schemas and destinations.
import pkg from "./pkg.y";
import env;
import fs;

export { ConfigOption, option, options, save, init, command, parent_project, preferences, cwd };

type ConfigOption = { key: str, section: str, label: str, choices: [str], value: str,
    default_value: str, help: str, personal: bool, multi: bool };

def problem(message: str) -> void { eprintln("ycc: ", message); exit(1) }

def cwd() -> str {
    match env.cwd() { { value: dir } => dir, { error: _ } => { problem("cannot determine current directory"); "" } }
}

def parent_project(dir: str) -> str {
    let p = pkg.pk_dir_of(dir);
    while p != dir {
        if fs.is_file(pkg.pk_join(p, "y.toml")) { return p }
        dir = p;
        p = pkg.pk_dir_of(dir)
    }
    ""
}

def user_path() -> str {
    let base = env.get("XDG_CONFIG_HOME") ?? "";
    if !base.starts_with("/") {
        let home = env.get("HOME") ?? "";
        if !home.starts_with("/") {
            let appdata = env.get("APPDATA") ?? "";
            if len(appdata) < 3 || appdata[1] != ':' { return "" }
            base = appdata.replace("\\", "/")
        } else { base = home + "/.config" }
    }
    base + "/ycc/config.toml"
}

def create(path: str, data: str) -> void {
    let file = match fs.create_new(path) { { value: f } => some(f), { error: _ } => none };
    if file == none { problem("cannot create " + path) }
    let wrote = fs.write_all(file!, bytes(data)) is Ok<long>;
    if !(fs.close(file!) is Ok<void>) || !wrote { problem("cannot write " + path) }
}

def init(dir: str) -> void {
    let name = dir[last_index_of(dir, "/") + 1:];
    name = join(split(name, "-"), "_");
    if !pkg.pk_is_ident(name) || pkg.pk_is_kw(name) || name in ["obj", "git"] { name = "app" }
    let manifest = pkg.pk_join(dir, "y.toml");
    let source = pkg.pk_join(dir, "src/main.y");
    let ignore = pkg.pk_join(dir, ".gitignore");
    for file in [manifest, source] {
        if fs.exists(file, false) { problem("refusing to overwrite " + file) }
    }
    let src = pkg.pk_dir_of(source);
    if fs.exists(src, false) && !fs.is_dir(src, false) { problem("expected a source directory, not a file or symlink: " + src) }
    if !(fs.make_dirs(pkg.pk_dir_of(source)) is Ok<void>) { problem("cannot create source directory") }
    create(source, "println(\"Hello, world!\");\n");
    create(manifest, "[package]\nname = \"" + name + "\"\n\n[bin]\n" + name + " = \"src/main.y\"\n");
    if !fs.exists(ignore, false) { create(ignore, "/build/\n") }
    eprintln("  Created ", name, " · y.toml, src/main.y")
}

def setting(key: str, section: str, label: str, choices: [str], help: str, multi: bool = false) -> ConfigOption {
    let v = len(choices) ? choices[0] : "";
    { key, section, label, choices, value: v, default_value: v, help,
      personal: section in ["Diagnostics", "Output", "Editor"], multi }
}

// A multi-value choice list is stored as a comma-separated string in
// ConfigOption.value, so scalar options keep the same representation.
def multi_value(o: ConfigOption, raw: str) -> str {
    let text = raw.trim();
    if text == "" || text.ends_with(",") { problem(o.key + " must not be empty") }
    let out: [str] = [];
    for part in split(text, ",") {
        let v = part.trim();
        if v == "" { problem(o.key + " must not be empty") }
        if !(v in o.choices) { problem(o.key + " wants " + join(o.choices, ", ")) }
        if v in out { problem(o.key + " repeats '" + v + "'") }
        out += v
    };
    if len(out) == 0 { problem(o.key + " must not be empty") }
    join(out, ",")
}

def schema() -> [ConfigOption] {
    let toggle = ["true", "false"];
    let auto = ["auto", "always", "never"];
    let out = [
        setting("package.name", "General", "Name", [], "An identifier used to import this package."),
        setting("package.lib", "Targets", "Library", [], "Path to the library entry file."),
        setting("package.src", "General", "Source roots", [], "Array of search paths, e.g. [\"src\"]."),
        setting("build.target", "Build", "Target", pkg.pk_build_choices("target"), "Operating systems to build for; comma-separated for several, Space in the editor.", true),
        setting("build.arch", "Build", "Architecture", pkg.pk_build_choices("arch"), "Architectures to build for; comma-separated for several, auto follows each target.", true),
        setting("build.optimize", "Build", "Optimize", pkg.pk_build_choices("optimize"), "Prefer execution speed or smaller executables."),
        setting("build.debug", "Build", "Debug symbols", pkg.pk_build_choices("debug"), "Include debugger symbols and line tables."),
        setting("build.warnings", "Build", "Warnings", pkg.pk_build_choices("warnings"), "Which warnings to report for this project."),
        setting("package.gc", "Build", "Garbage collector", ["auto", "never", "always", "stress", "poison"], "Auto uses collection only when needed."),
        setting("package.harden", "Advanced", "Hardening", ["none", "standard", "strict"], "Select runtime protections."),
        setting("package.subsystem", "Advanced", "Windows subsystem", ["console", "gui"], "Use gui to run without a console on Windows."),
        setting("diagnostics.format", "Diagnostics", "Format", ["compact", "context", "rich"], "How much source context to show."),
        setting("diagnostics.color", "Diagnostics", "Color", auto, "Auto colors terminals only; respects NO_COLOR."),
        setting("diagnostics.highlight", "Diagnostics", "Syntax highlight", toggle, "Color source tokens in diagnostics."),
        setting("diagnostics.group", "Diagnostics", "Group nearby", toggle, "Share source excerpts for nearby findings."),
        setting("diagnostics.links", "Editor", "File links", auto, "Clickable source locations in supporting terminals."),
        setting("diagnostics.editor", "Editor", "Editor", ["auto", "vscode"], "Use native terminal links or open in VS Code."),
        setting("output.stats", "Output", "Build statistics", ["summary", "breakdown", "none", "full"], "Size contributions in the final image."),
        setting("output.test_progress", "Output", "Test progress", ["summary", "rolling", "simple"], "Final report only, scrolling test history, or a one-line spinner.")
    ];
    for key in ["version", "description", "license", "authors", "obfuscate", "obfuscate_seed", "obfuscate_map"] {
        out += setting("package." + key, "Advanced", key, [], "Optional package " + key + ".")
    }
    for key in pkg.pk_web_keys() {
        out += setting("web." + key, "Web", key, [], "Page setting for web builds.")
    }
    out
}

def option(key: str) -> ConfigOption {
    for o in schema() { if o.key == key { return o } }
    let parts = split(key, ".");
    if len(parts) == 2 && pkg.pk_is_key(parts[1]) {
        let name = parts[1];
        if parts[0] == "bin" { return setting(key, "Targets", name, [], "Entry file for this executable.") }
        if parts[0] == "dependencies" { return setting(key, "Dependencies", name, [], "Inline table, e.g. { path = \"../lib\" }.") }
        if parts[0] == "defines" { return setting(key, "Advanced", name, [], "String input to compile-time generators.") }
    }
    problem("unknown setting: " + key);
    schema()[0]
}

def read_config(path: str) -> str {
    if !fs.exists(path, false) { return "" }
    match fs.read_text(path) { { value: text } => text, { error: _ } => { problem("cannot read " + path); "" } }
}

def validate_option(o: ConfigOption) -> void {
    if o.multi {
        o.value = multi_value(o, o.value);
        return
    };
    if len(o.choices) && !(o.value in o.choices) && o.key != "package.harden" {
        problem(o.key + " wants " + join(o.choices, ", "))
    }
}

def personal(text: str, path: str) -> {str => str} {
    let values: {str => str} = {};
    for e in pkg.pk_toml(text, path) {
        if (e.tab != "diagnostics" && e.tab != "output") || e.n >= 0 { problem(path + ": unknown table [" + e.tab + "]") }
        if !e.key { continue }
        let o = option(e.tab + "." + e.key);
        o.value = pkg.pk_want_str(e, path + ":" + e.line as str + ": ");
        validate_option(o);
        values[o.key] = o.value
    }
    values
}

def preferences() -> {str => str} {
    let path = user_path();
    personal(read_config(path), path)
}

def options(dir: str) -> [ConfigOption] {
    let values = preferences();
    let out: [ConfigOption] = [];
    for o in schema() {
        if o.personal { o.value = values[o.key] ?? o.default_value }
        if o.personal || dir != "" { out += o }
    }
    if !dir { return out }
    let path = pkg.pk_join(dir, "y.toml");
    let text = read_config(path);
    let defaults = pkg.pk_manifest_text(text, path).build;
    let lines = split(text, "\n");
    for e in pkg.pk_toml(text, path) {
        if !e.key { continue }
        let key = e.tab + "." + e.key;
        let line = pkg.pk_uncomment(lines[e.line - 1]);
        let raw = trim(line[index_of(line, "=") + 1:]);
        let v = if e.tab == "build" { defaults[e.key]! } else if raw.starts_with("[") || raw.starts_with("{") { raw } else { e.s };
        let found = false;
        for o in out { if o.key == key { o.value = v; found = true; break } }
        if !found { let o = option(key); o.value = v; out += o }
    }
    out
}

def multi_toml(value: str) -> str {
    let parts = split(value, ",");
    if len(parts) <= 1 { return pkg.pk_tq(value) }
    let out: [str] = [];
    for p in parts { out += pkg.pk_tq(p) }
    "[" + join(out, ", ") + "]"
}

// Patch one value in place, retaining comments and the order of unrelated keys.
def patch(text: str, path: str, o: ConfigOption) -> str {
    let parts = split(o.key, ".");
    let lines = split(text, "\n");
    if text.ends_with("\n") { lines += "" }
    let value = o.value;
    if value.contains("\n") || value.contains("\r") { problem("expected a single-line value") }
    let literal = parts[0] == "dependencies" || o.key in ["package.src", "web.env", "web.defines"] ||
        (o.key in ["web.files", "web.args", "package.authors"] && value.starts_with("["));
    let rhs = if o.multi { multi_toml(value) } else if literal { value } else { pkg.pk_tq(value) };
    let remove = value == o.default_value;
    let after = -1;
    for e in pkg.pk_toml(text, path) {
        if e.tab != parts[0] { continue }
        after = e.line;
        if e.key != parts[1] { continue }
        let line = lines[e.line - 1];
        let code = pkg.pk_uncomment(line);
        let suffix = line[len(code):];
        if remove {
            if suffix == "" { lines.remove(e.line - 1); } else { lines[e.line - 1] = suffix }
        } else {
            let old = trim(code[index_of(code, "=") + 1:]);
            let i = index_of(code, old);
            lines[e.line - 1] = line[:i] + rhs + line[i + len(old):]
        }
        return join(lines, "\n")
    }
    if remove { return text }
    let entry = parts[1] + " = " + rhs;
    if after < 0 {
        let prefix = text == "" ? "" : (text.ends_with("\n") ? text + "\n" : text + "\n\n");
        return prefix + "[" + parts[0] + "]\n" + entry + "\n"
    }
    lines[after - 1] += "\n" + entry;
    join(lines, "\n")
}

def save(dir: str, changes: [ConfigOption]) -> void {
    let file = pkg.pk_join(dir, "y.toml");
    let user = user_path();
    let edit_project = !changes.all(o => o.personal);
    let edit_user = !changes.all(o => !o.personal);
    if edit_project && !dir { problem("no project selected") }
    let old = edit_project ? read_config(file) : "";
    if edit_project { pkg.pk_manifest_text(old, file) }
    let before = edit_user ? read_config(user) : "";
    if edit_user { personal(before, user) }
    let project = old;
    let prefs = before;
    for o in changes {
        validate_option(o);
        if o.personal { prefs = patch(prefs, user, o) }
        else { project = patch(project, file, o) }
    }
    if project != old { pkg.pk_manifest_text(project, file) }
    if prefs != before {
        if !user { problem("set HOME or XDG_CONFIG_HOME to save preferences") }
        personal(prefs, user);
        if !(fs.make_dirs(pkg.pk_dir_of(user)) is Ok<void>) || !pkg.pk_publish(user, prefs) { problem("cannot save " + user) }
    }
    if project != old && !pkg.pk_publish(file, project) { problem("cannot save " + file) }
}

def command(args: [str], mode: str, dir: str) -> long {
    let op = args[0];
    if op in ["--help", "-h"] {
        println("Usage: ycc config [-u|-p] [list|get KEY|set KEY VALUE|reset KEY]\nWithout a command, open the interactive settings editor.");
        return 0
    }
    if op == "list" && len(args) == 1 {
        for o in options(dir) {
            if mode != "project" || !o.personal { println(o.key, " = ", o.value) }
        }
        return 0
    }
    if !(op in ["get", "set", "reset"]) || len(args) != (op == "set" ? 3 : 2) { problem("see ycc config --help") }
    let o = option(args[1]);
    if (o.personal && mode == "project") || (!o.personal && mode == "user") { problem("wrong scope for " + o.key) }
    if !o.personal && !dir { problem("no y.toml here; run ycc init in the project root") }
    if o.personal { dir = "" }
    if op == "get" {
        for item in options(dir) { if item.key == o.key { println(item.value); return 0 } }
        problem("no such setting: " + o.key)
    }
    if op == "set" { o.value = args[2] }
    save(dir, [o]);
    eprintln("  Saved ", o.key, " → ", o.personal ? user_path() : "y.toml");
    0
}
