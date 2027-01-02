// Read the same public declarations and hover comments as the reader's checkout.
// Token offsets keep defaults, promises and generic constraints in source form.
import std.fs;
import std.path;
import lexer from "../y/lexer.y";

export { Entry, entries, modules };

type Entry = { name: str, group: str, signature: str, doc: str };

def fail(message: str) -> void {
    eprintln("bookgen: ", message)
    exit(1)
}

def read(file: str) -> str {
    if let { value } = fs.read_text(file) { return value }
    fail("cannot read " + file)
    ""
}

// The public boundary is a flat .y file or a directory's namesake file.
// Companion files (sort.generic.y, audio.web.y) belong to the same import;
// nested helpers do not.
def modules() -> [str] {
    let out: [str] = []
    if let { value: names } = fs.list_dir("src/y/std") {
        for name in names {
            if name.ends_with(".y") && !name[:name.length - 2].contains(".") {
                out += name[:name.length - 2]
            } else if fs.is_file("src/y/std/" + name + "/" + name + ".y") {
                out += name
            }
        }
    } else {
        fail("cannot enumerate src/y/std")
    }
    out
}

// Skip nested types and literal defaults. A brace after -> starts a record
// or map return type, not the function body.
def signature_end(ts: [lexer.Tok], start: long) -> long {
    let depth = 0
    for i in start + 1..len(ts) {
        // Literal values can be punctuation too. Only count actual delimiters.
        if depth == 0 && ts[i].col == 1 { return i }
        if ts[i].end - ts[i].off != 1 { continue }
        let v = ts[i].v
        if depth == 0 {
            if v == ";" { return i }
            if v == "=" && ts[start].v == "ndef" { return i }
            // Typed coefficient tables have hundreds of initializer digits.
            if v == "=" && ts[start].v == "let" && ts[i + 1].v == "[" { return i }
            if ts[start].v == "def" && v == "{" && ts[i - 1].v != "->" { return i }
        }
        if v == "(" || v == "{" || v == "[" { depth++ }
        if v == ")" || v == "}" || v == "]" { depth-- }
    }
    len(ts) - 1
}

// Resolve relative to the importing file. Normalize before checking `seen`
// so repeated imports (including cycles through ./ or ../) are visited once.
def splice_path(file: str, relative: str) -> str {
    let parts: [str] = []
    for part in path.join(path.dirname(file), relative).split("/") {
        if part == "." { continue }
        if part == ".." && parts.length && parts[parts.length - 1] != ".." {
            parts.pop()
        } else { parts += part }
    }
    "/".join(parts)
}

def collect(file: str, generic: bool, names: { str => bool }, seen: { str => bool }, out: [Entry]) -> void {
    if file in seen { return }
    let root = !seen.length
    seen[file] = true
    let src = read(file)
    let ts = lexer.tokenize_lsp(src)
    let kinds = ["def", "ndef", "type", "distinct", "const", "let", "enum"]
    if root && !generic {
        for i in 0..len(ts) {
            if ts[i].col != 1 || ts[i].v != "export" { continue }
            for j in i + 2..len(ts) {
                let v = ts[j].v
                if v == "}" { break }
                if v != "," && !v.starts_with("/") { names[v] = false }
            }
            break
        }
        if !names.length { fail("missing exports in " + file) }
    }
    for i in 0..len(ts) {
        let t = ts[i]
        if t.col != 1 { continue }
        // Only `import name from "path"` splices definitions into the
        // root's export scope. Named modules and selections stay separate.
        if t.v == "import" && i + 3 < ts.length && ts[i + 1].t == K.id &&
            ts[i + 2].v == "from" && ts[i + 3].t == K.str {
            self(splice_path(file, ts[i + 3].v), generic, names, seen, out)
            continue
        }
        if !(t.v in kinds) { continue }
        let j = i + 1
        let group = "Functions"
        if t.v == "type" || t.v == "distinct" || t.v == "enum" {
            group = "Types"
            if t.v == "distinct" { j++ }
        } else if t.v == "let" || t.v == "const" {
            group = "Values"
        } else if ts[j].v == "new" && ts[j + 1].v != "(" {
            group = "Constructors"
            j++
        } else if ts[j].v == "(" {
            let receiver = j + 3
            while j < ts.length && ts[j].v != ")" { j++ }
            if j + 1 >= ts.length { fail("missing receiver in " + file) }
            group = src[ts[receiver].off:ts[j].off].trim() + " methods"
            j++
            // `get position()` is a property; `get()` is an ordinary method.
            if (ts[j].v == "get" || ts[j].v == "set") && ts[j + 1].t == K.id { j++ }
        }
        let name = ts[j].v
        if !generic && !(name in names) { continue }
        names[name] = true
        let end = signature_end(ts, i)
        let signature = src[t.off:ts[end - 1].end]
        let doc = ""
        if i > 0 && ts[i - 1].v.starts_with("/**") {
            let comment = ts[i - 1].v
            doc = comment[3:len(comment) - 2].trim().replace("\n", " ")
        }
        out += { name, group, signature, doc }
    }
}

def declarations(file: str, generic: bool, out: [Entry]) -> void {
    let names: { str => bool } = {}
    collect(file, generic, names, {}, out)
    for name, found in names {
        if !found { fail(file + ": no declaration for export " + name) }
    }
}

def entries(name: str) -> [Entry] {
    let base = "src/y/std/" + name
    let file = if fs.is_dir(base) { base + "/" + name } else { base }
    let out: [Entry] = []
    declarations(file + ".y", false, out)
    if fs.exists(base + ".generic.y") { declarations(base + ".generic.y", true, out) }
    out
}
